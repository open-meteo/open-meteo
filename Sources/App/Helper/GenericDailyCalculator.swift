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
}

struct DailyReaderConverter<Reader: GenericReaderOptionalProtocol, DailyVariable: DailyVariableCalculatable>: GenericReaderOptionalProtocol where Reader.VariableOpt == DailyVariable.Variable, DailyVariable: GenericVariableMixable {
    typealias VariableOpt = DailyVariable
    let reader: Reader
    
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        reader.visitGridPoints(visit)
    }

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

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }
    
    func getPrepared(variable: DailyVariable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
        let hourly = time.with(dtSeconds: 3600)
        let dt = max(3600, reader.modelDtSeconds)
        let model = time.with(dtSeconds: dt)
        let steps = 86400 / dt

        switch variable.aggregation {
        case .none:
            return nil
        case .max(let input):
            return reader.getPrepared(variable: input, time: hourly, in: context)?.map(time: time.time) { DataAndUnit($0.data.max(by: 24), $0.unit) }
        case .min(let input):
            return reader.getPrepared(variable: input, time: hourly, in: context)?.map(time: time.time) { DataAndUnit($0.data.min(by: 24), $0.unit) }
        case .mean(let input):
            return reader.getPrepared(variable: input, time: model, in: context)?.map(time: time.time) { DataAndUnit($0.data.mean(by: steps), $0.unit) }
        case .minTwo(let interval, let fallback):
            // Interval extrema describe the preceding timestep ending at the next midnight.
            if let input = reader.getPrepared(variable: interval, time: model.with(time: model.time.add(dt)), in: context) {
                return input.map(time: time.time) { DataAndUnit($0.data.min(by: steps), $0.unit) }
            }
            return reader.getPrepared(variable: fallback, time: hourly, in: context)?.map(time: time.time) { DataAndUnit($0.data.min(by: 24), $0.unit) }
        case .maxTwo(let interval, let fallback):
            if let input = reader.getPrepared(variable: interval, time: model.with(time: model.time.add(dt)), in: context) {
                return input.map(time: time.time) { DataAndUnit($0.data.max(by: steps), $0.unit) }
            }
            return reader.getPrepared(variable: fallback, time: hourly, in: context)?.map(time: time.time) { DataAndUnit($0.data.max(by: 24), $0.unit) }
        case .sum(let input):
            // Preserve historical 00–23 sampling for accumulations and radiation.
            return reader.getPrepared(variable: input, time: model, in: context)?.map(time: time.time) { DataAndUnit($0.data.sum(by: steps), $0.unit) }
        case .radiationSum(let input):
            return reader.getPrepared(variable: input, time: model, in: context)?.map(time: time.time) { data in
                DataAndUnit(data.data.map { $0 * Float(dt) / 1000000 }.sum(by: steps).round(digits: 2), .megajoulePerSquareMetre)
            }
        case .precipitationHours(let input):
            return reader.getPrepared(variable: input, time: model, in: context)?.map(time: time.time) { data in
                DataAndUnit(data.data.map { $0 > 0.001 ? Float(dt / 3600) : 0 }.sum(by: steps), .hours)
            }
        case .dominantDirection(let velocity, let direction):
            guard let speed = reader.getPrepared(variable: velocity, time: model, in: context),
                  let direction = reader.getPrepared(variable: direction, time: model, in: context) else { return nil }
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in
                let speed = try await read(speed).data
                let direction = try await read(direction).data
                let u = zip(speed, direction).map(Meteorology.uWind).sum(by: steps)
                let v = zip(speed, direction).map(Meteorology.vWind).sum(by: steps)
                return DataAndUnit(Meteorology.windirectionFast(u: u, v: v), .degreeDirection)
            }
        case .dominantDirectionComponents(let u, let v):
            guard let u = reader.getPrepared(variable: u, time: model, in: context),
                  let v = reader.getPrepared(variable: v, time: model, in: context) else { return nil }
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in
                try await DataAndUnit(Meteorology.windirectionFast(u: read(u).data.sum(by: steps), v: read(v).data.sum(by: steps)), .degreeDirection)
            }
        }
    }
}
