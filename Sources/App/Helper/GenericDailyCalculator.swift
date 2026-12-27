import Foundation

protocol DailyVariableCalculatable {
    associatedtype Variable
    var aggregation: DailyAggregation<Variable> { get }
}

enum DailyAggregation<WeatherVariable> {
    case none
    case max(WeatherVariable)
    case min(WeatherVariable)
    case maxTwo(intervalMax: WeatherVariable, hourly: WeatherVariable)
    case minTwo(intervalMin: WeatherVariable, hourly: WeatherVariable)
    case mean(WeatherVariable)
    case sum(WeatherVariable)
    case radiationSum(WeatherVariable)
    case precipitationHours(WeatherVariable)
    case dominantDirection(velocity: WeatherVariable, direction: WeatherVariable)
    case dominantDirectionComponents(u: WeatherVariable, v: WeatherVariable)

    /// Return 0, 1 or 2 weahter variables which should be prefetched
    var variables: (WeatherVariable?, WeatherVariable?) {
        switch self {
        case .none:
            return (nil, nil)
        case .max(let weatherVariable):
            return (weatherVariable, nil)
        case .min(let weatherVariable):
            return (weatherVariable, nil)
        case .maxTwo(intervalMax: let a, hourly: let b):
            return (a, b)
        case .minTwo(intervalMin: let a, hourly: let b):
            return (a, b)
        case .mean(let weatherVariable):
            return (weatherVariable, nil)
        case .sum(let weatherVariable):
            return (weatherVariable, nil)
        case .radiationSum(let weatherVariable):
            return (weatherVariable, nil)
        case .precipitationHours(let weatherVariable):
            return (weatherVariable, nil)
        case .dominantDirection(let velocity, let direction):
            return (velocity, direction)
        case .dominantDirectionComponents(let u, let v):
            return (u, v)
        }
    }
}

struct DailyReaderConverter<Reader: GenericReaderOptionalProtocol, DailyVariable: DailyVariableCalculatable>: GenericReaderOptionalProtocol where Reader.VariableOpt == DailyVariable.Variable, DailyVariable: GenericVariableMixable {
    typealias VariableOpt = DailyVariable
    let reader: Reader
    
    var modelLat: Float {
        reader.modelLat
    }
    
    var modelLon: Float {
        reader.modelLon
    }
    
    var modelElevation: ElevationOrSea {
        reader.modelElevation
    }
    
    var targetElevation: Float {
        reader.targetElevation
    }
    
    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }

    func releaseCache() {
        reader.releaseCache()
    }
    
    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }
    
    func get(variable: DailyVariable, time timeDaily: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        /// Max/Min require sampling to 1h data
        let time1h = timeDaily.with(dtSeconds: 3600)
        let modelDtSeconds = max(3600, reader.modelDtSeconds)
        let timeModel = timeDaily.with(dtSeconds: modelDtSeconds)
        let stepsModel = 24 * 3600 / modelDtSeconds

        switch variable.aggregation {
        case .none:
            return nil
        case .max(let variable):
            guard let data = try await reader.get(variable: variable, time: time1h) else {
                return nil
            }
            return DataAndUnit(data.data.max(by: 24), data.unit)
        case .min(let variable):
            guard let data = try await reader.get(variable: variable, time: time1h) else {
                return nil
            }
            return DataAndUnit(data.data.min(by: 24), data.unit)
        case .mean(let variable):
            guard let data = try await reader.get(variable: variable, time: timeModel) else {
                return nil
            }
            return DataAndUnit(data.data.mean(by: stepsModel), data.unit)
        case .minTwo(let interval, let hourly), .maxTwo(let interval, let hourly):
            let minimum = if case .minTwo = variable.aggregation { true } else { false }
            // Interval extrema cover the preceding timestep, including the one ending at the next midnight.
            let timeInterval = timeModel.with(time: timeModel.time.add(modelDtSeconds))
            let intervals = try await reader.get(variable: interval, time: timeInterval)
            var daily = [Float]()
            daily.reserveCapacity(timeDaily.time.count)
            var needsHourly = false
            for day in 0..<timeDaily.time.count {
                let value = intervals.map { Self.extreme($0.data, day: day, steps: stepsModel, minimum: minimum) } ?? .nan
                daily.append(value)
                if value.isNaN { needsHourly = true }
            }
            // Historical coverage can start partway through a request. Keep complete days' subhourly peaks.
            if needsHourly, let temperatures = try await reader.get(variable: hourly, time: time1h) {
                for day in daily.indices where daily[day].isNaN {
                    daily[day] = Self.extreme(temperatures.data, day: day, steps: 24, minimum: minimum)
                }
                return DataAndUnit(daily, temperatures.unit)
            }
            return intervals.map { DataAndUnit(daily, $0.unit) }
        case .sum(let variable):
            // Keep aggregating hours 00–23 for backwards compatibility with historical results,
            // even though accumulations describe the preceding model timestep.
            guard let data = try await reader.get(variable: variable, time: timeModel) else {
                return nil
            }
            return DataAndUnit(data.data.sum(by: stepsModel), data.unit)
        case .radiationSum(let variable):
            // Keep aggregating hours 00–23 for backwards compatibility with historical results,
            // even though solar radiation describes the preceding model timestep.
            guard let data = try await reader.get(variable: variable, time: timeModel) else {
                return nil
            }
            // 3600s only for hourly data of source
            return DataAndUnit(data.data.map({ $0 * Float(modelDtSeconds) / 1000000 }).sum(by: stepsModel).round(digits: 2), .megajoulePerSquareMetre)
        case .precipitationHours(let variable):
            guard let data = try await reader.get(variable: variable, time: timeModel) else {
                return nil
            }
            return DataAndUnit(data.data.map({ $0 > 0.001 ? Float(modelDtSeconds / 3600) : 0 }).sum(by: stepsModel), .hours)
        case .dominantDirection(velocity: let velocity, direction: let direction):
            guard let speed = try await reader.get(variable: velocity, time: timeModel)?.data,
                  let direction = try await reader.get(variable: direction, time: timeModel)?.data else {
                return nil
            }
            // vector addition
            let u = zip(speed, direction).map(Meteorology.uWind).sum(by: stepsModel)
            let v = zip(speed, direction).map(Meteorology.vWind).sum(by: stepsModel)
            return DataAndUnit(Meteorology.windirectionFast(u: u, v: v), .degreeDirection)
        case .dominantDirectionComponents(u: let u, v: let v):
            guard let u = try await reader.get(variable: u, time: timeModel)?.data,
                  let v = try await reader.get(variable: v, time: timeModel)?.data else {
                return nil
            }
            return DataAndUnit(Meteorology.windirectionFast(u: u.sum(by: stepsModel), v: v.sum(by: stepsModel)), .degreeDirection)
        }
    }
    
    private static func extreme(_ values: [Float], day: Int, steps: Int, minimum: Bool) -> Float {
        let start = day * steps
        guard steps > 0, start + steps <= values.count else { return .nan }
        var result = values[start]
        guard !result.isNaN else { return .nan }
        for value in values[(start + 1)..<(start + steps)] {
            guard !value.isNaN else { return .nan }
            result = minimum ? min(result, value) : max(result, value)
        }
        return result
    }

    func prefetchData(variable: DailyVariable, time timeDaily: TimerangeDtAndSettings) async throws -> Bool {
        let modelDtSeconds = max(3600, reader.modelDtSeconds)
        let time = timeDaily.with(dtSeconds: modelDtSeconds)
        if let v0 = variable.aggregation.variables.0 {
            switch variable.aggregation {
            case .minTwo, .maxTwo:
                let timeInterval = time.with(time: time.time.add(modelDtSeconds))
                let _ = try await reader.prefetchData(variable: v0, time: timeInterval)
            default:
                let _ = try await reader.prefetchData(variable: v0, time: time)
            }
        }
        if let v1 = variable.aggregation.variables.1 {
            let _ = try await reader.prefetchData(variable: v1, time: time)
        }
        return true
    }
    
}

/*extension GenericReaderMixable {
    func getDaily<V: DailyVariableCalculatable, Units: ApiUnitsSelectable>(variable: V, params: Units, time timeDaily: TimerangeDt) throws -> DataAndUnit? where V.Variable == MixingVar {
        let time = timeDaily.with(dtSeconds: 3600)
        fatalError()
    }
    
    func prefetchDaily<V: DailyVariableCalculatable>(variables: [V], time timeDaily: TimerangeDt) throws where V.Variable == MixingVar {
        fatalError()
    }
}*/

/*extension GenericReaderProtocol {
    func getDaily<V: DailyVariableCalculatable, Units: ApiUnitsSelectable>(variable: V, params: Units, time timeDaily: TimerangeDtAndSettings) async throws -> DataAndUnit where V.Variable == MixingVar {
        let time = timeDaily.with(dtSeconds: 3600)
        switch variable.aggregation {
        case .none:
            return DataAndUnit(.init(repeating: .nan, count: timeDaily.time.count), .undefined)
        case .max(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.max(by: 24), data.unit)
        case .min(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.min(by: 24), data.unit)
        case .maxTwo(let variable, _):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.max(by: 24), data.unit)
        case .minTwo(let variable, _):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.min(by: 24), data.unit)
        case .mean(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.mean(by: 24), data.unit)
        case .sum(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.sum(by: 24), data.unit)
        case .radiationSum(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            // 3600s only for hourly data of source
            return DataAndUnit(data.data.map({ $0 * 0.0036 }).sum(by: 24).round(digits: 2), .megajoulePerSquareMetre)
        case .precipitationHours(let variable):
            let data = try await get(variable: variable, time: time).convertAndRound(params: params)
            return DataAndUnit(data.data.map({ $0 > 0.001 ? 1 : 0 }).sum(by: 24), .hours)
        case .dominantDirection(velocity: let velocity, direction: let direction):
            let speed = try await get(variable: velocity, time: time).data
            let direction = try await get(variable: direction, time: time).data
            // vector addition
            let u = zip(speed, direction).map(Meteorology.uWind).sum(by: 24)
            let v = zip(speed, direction).map(Meteorology.vWind).sum(by: 24)
            return DataAndUnit(Meteorology.windirectionFast(u: u, v: v), .degreeDirection)
        case .dominantDirectionComponents(u: let u, v: let v):
            let u = try await get(variable: u, time: time).data
            let v = try await get(variable: v, time: time).data
            return DataAndUnit(Meteorology.windirectionFast(u: u.sum(by: 24), v: v.sum(by: 24)), .degreeDirection)
        }
    }

    func prefetchData<V: DailyVariableCalculatable>(variables: [V], time timeDaily: TimerangeDtAndSettings) async throws where V.Variable == MixingVar {
        let time = timeDaily.with(dtSeconds: 3600)
        for variable in variables {
            if let v0 = variable.aggregation.variables.0 {
                try await prefetchData(variable: v0, time: time)
            }
            if let v1 = variable.aggregation.variables.1 {
                try await prefetchData(variable: v1, time: time)
            }
        }
    }
    
    func prefetchData<V: DailyVariableCalculatable>(variable: V, time timeDaily: TimerangeDtAndSettings) async throws where V.Variable == MixingVar {
        let time = timeDaily.with(dtSeconds: 3600)
        if let v0 = variable.aggregation.variables.0 {
            try await prefetchData(variable: v0, time: time)
        }
        if let v1 = variable.aggregation.variables.1 {
            try await prefetchData(variable: v1, time: time)
        }
    }
}*/

/*extension GenericReaderMulti {
    func getDaily<V: DailyVariableCalculatable, Units: ApiUnitsSelectable>(variable: V, params: Units, time timeDaily: TimerangeDtAndSettings) async throws -> DataAndUnit? where V.Variable == Variable {
        let time = timeDaily.with(dtSeconds: 3600)

        switch variable.aggregation {
        case .none:
            return nil
        case .max(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            return DataAndUnit(data.data.max(by: 24), data.unit)
        case .min(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            return DataAndUnit(data.data.min(by: 24), data.unit)
        case .minTwo(let variable, let b):
            if let data = try await get(variable: variable, time: time) {
                return DataAndUnit(data.data.min(by: 24), data.unit)
            }
            guard let data = try await get(variable: b, time: time) else {
                return nil
            }
            return DataAndUnit(data.data.min(by: 24), data.unit)
        case .maxTwo(let variable, let b):
            if let data = try await get(variable: variable, time: time) {
                return DataAndUnit(data.data.max(by: 24), data.unit)
            }
            guard let data = try await get(variable: b, time: time) else {
                return nil
            }
            return DataAndUnit(data.data.mean(by: 24), data.unit)
        case .mean(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            return DataAndUnit(data.data.mean(by: 24), data.unit)
        case .sum(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            return DataAndUnit(data.data.sum(by: 24), data.unit)
        case .radiationSum(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            // 3600s only for hourly data of source
            return DataAndUnit(data.data.map({ $0 * 0.0036 }).sum(by: 24).round(digits: 2), .megajoulePerSquareMetre)
        case .precipitationHours(let variable):
            guard let data = try await get(variable: variable, time: time)?.convertAndRound(params: params) else {
                return nil
            }
            return DataAndUnit(data.data.map({ $0 > 0.001 ? 1 : 0 }).sum(by: 24), .hours)
        case .dominantDirection(velocity: let velocity, direction: let direction):
            guard let speed = try await get(variable: velocity, time: time)?.data,
                  let direction = try await get(variable: direction, time: time)?.data else {
                return nil
            }
            // vector addition
            let u = zip(speed, direction).map(Meteorology.uWind).sum(by: 24)
            let v = zip(speed, direction).map(Meteorology.vWind).sum(by: 24)
            return DataAndUnit(Meteorology.windirectionFast(u: u, v: v), .degreeDirection)
        case .dominantDirectionComponents(u: let u, v: let v):
            guard let u = try await get(variable: u, time: time)?.data,
                  let v = try await get(variable: v, time: time)?.data else {
                return nil
            }
            return DataAndUnit(Meteorology.windirectionFast(u: u.sum(by: 24), v: v.sum(by: 24)), .degreeDirection)
        }
    }

    func prefetchData<V: DailyVariableCalculatable>(variables: [V], time timeDaily: TimerangeDtAndSettings) async throws where V.Variable == Variable {
        let time = timeDaily.with(dtSeconds: 3600)
        for variable in variables {
            if let v0 = variable.aggregation.variables.0 {
                let _ = try await prefetchData(variable: v0, time: time)
            }
            if let v1 = variable.aggregation.variables.1 {
                let _ = try await prefetchData(variable: v1, time: time)
            }
        }
    }
    
    func prefetchData<V: DailyVariableCalculatable>(variable: V, time timeDaily: TimerangeDtAndSettings) async throws where V.Variable == Variable {
        let time = timeDaily.with(dtSeconds: 3600)
        if let v0 = variable.aggregation.variables.0 {
            let _ = try await prefetchData(variable: v0, time: time)
        }
        if let v1 = variable.aggregation.variables.1 {
            let _ = try await prefetchData(variable: v1, time: time)
        }
    }
}
*/
