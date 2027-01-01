import Foundation

/// Extend dependency reads and prefetches without changing the requested output range.
enum ReadPadding {
    case none
    /// Include the next mean at the requested resolution for endpoint interpolation.
    case nextStep

    func readTime(_ time: TimerangeDtAndSettings) -> TimerangeDtAndSettings {
        switch self {
        case .none:
            return time
        case .nextStep:
            guard !time.range.isEmpty else { return time }
            return time.with(time: TimerangeDt(start: time.range.lowerBound, to: time.range.upperBound.add(time.dtSeconds), dtSeconds: time.dtSeconds))
        }
    }
}

/**
 Abstract derived variables into a graph. Allows recursive dependencies between variables. There is no protection against circular dependencies. The graph must be constructed without loops.
 */
indirect enum DerivedMapping<Variable>: GenericVariableMixable {
    enum RawOrMapped {
        case raw(Variable)
        case mapped(DerivedMapping)
    }
    
    case direct(Variable)
    case ensemble(Variable, EnsembleReduction)
    /// Resolve soil type lazily; prefetch only the moisture dependency.
    /// Requires static soil types encoded using the ERA5 classification.
    case soilMoistureIndex(RawOrMapped)
    case directShift24Hour(Variable)
    /// Analytical extrema over each backwards-looking output interval.
    case hermiteIntervalExtrema(Variable, minimum: Bool)
    /// Read additional samples before the requested range and return a trailing mean aligned to the request.
    case runningMean(Variable, windowSeconds: Int, maximumStepSeconds: Int)
    //case independent((TimerangeDtAndSettings) -> DataAndUnit)
    case one(RawOrMapped, padding: ReadPadding = .none, (DataAndUnit, TimerangeDtAndSettings) -> (DataAndUnit))
    case two(RawOrMapped, RawOrMapped, padding: ReadPadding = .none, (DataAndUnit, DataAndUnit, TimerangeDtAndSettings) -> (DataAndUnit))
    case three(RawOrMapped, RawOrMapped, RawOrMapped, (DataAndUnit, DataAndUnit, DataAndUnit, TimerangeDtAndSettings) -> (DataAndUnit))
    case four(RawOrMapped, RawOrMapped, RawOrMapped, RawOrMapped, (DataAndUnit, DataAndUnit, DataAndUnit, DataAndUnit, TimerangeDtAndSettings) -> (DataAndUnit))
    
    case weatherCode(cloudcover: RawOrMapped, precipitation: Variable, convectivePrecipitation: RawOrMapped?, snowfallCentimeters: RawOrMapped, gusts: Variable?, cape: Variable?, liftedIndex: Variable?, convectiveInhibition: Variable?, boundaryLayerHeight: Variable?, visibilityMeters: Variable?, categoricalFreezingRain: Variable?)
    /// Mapping that depends on the location of the reader (model coordinates or elevation).
    /// The closure is called with the reader that evaluates the mapping, so the enclosing graph does not capture a location and can be shared between locations.
    case located((any GenericReaderBaseProtocol) -> DerivedMapping)
    
    init?(rawValue: String) {
        fatalError("DerivedMapping must not be used via string initializer")
    }
    
    var rawValue: String {
        fatalError("DerivedMapping must not be used via string initializer")
    }
    
    
    static func direct(_ variable: Variable?) -> Self? {
        guard let variable else {
            return nil
        }
        return .direct(variable)
    }

    /// Promote a resolved input to a complete mapping without wrapping an existing derived graph.
    static func from(input: RawOrMapped) -> Self? {
        switch input {
        case .raw(let variable):
            return .direct(variable)
        case .mapped(let mapping):
            return mapping
        }
    }
    
    static func windSpeed(speed: Variable?, levelFrom: Float, levelTo: Float) -> Self? {
        guard let speed else {
            return nil
        }
        let factor = Meteorology.scaleWindFactor(from: levelFrom, to: levelTo)
        return .one(.raw(speed), {speed, _ in
            return DataAndUnit(speed.data.map{$0*factor}, .metrePerSecond)
        })
    }
    
    static func windSpeed(u: Variable?, v: Variable?) -> Self? {
        guard let u, let v else {
            return nil
        }
        return windSpeed(u: RawOrMapped.raw(u), v: RawOrMapped.raw(v))
    }

    static func windSpeed(u: RawOrMapped?, v: RawOrMapped?) -> Self? {
        guard let u, let v else {
            return nil
        }
        return .two(u, v, {u, v, _ in
            return DataAndUnit(zip(u.data, v.data).map(Meteorology.windspeed), .metrePerSecond)
        })
    }
    
    static func windSpeed(u: Variable?, v: Variable?, levelFrom: Float, levelTo: Float) -> Self? {
        guard let u, let v else {
            return nil
        }
        return .two(.raw(u), .raw(v), {u, v, _ in
            return DataAndUnit(Meteorology.windspeed(u: u.data, v: v.data, levelFrom: levelFrom, levelTo: levelTo), .metrePerSecond)
        })
    }
    
    /// Optionally rotate grid-relative wind direction to true north using an angle in degrees.
    /// Swap legacy storage labels before calculating direction when `swapUVComponents` is set.
    static func windDirection(u: Variable?, v: Variable?, trueNorth: Float? = nil, swapUVComponents: Bool = false) -> Self? {
        guard let u, let v else {
            return nil
        }
        return windDirection(u: RawOrMapped.raw(u), v: RawOrMapped.raw(v), trueNorth: trueNorth, swapUVComponents: swapUVComponents)
    }

    static func windDirection(u: RawOrMapped?, v: RawOrMapped?, trueNorth: Float? = nil, swapUVComponents: Bool = false) -> Self? {
        guard let u, let v else {
            return nil
        }
        return .two(swapUVComponents ? v : u, swapUVComponents ? u : v, {u, v, _ in
            var direction = Meteorology.windirectionFast(u: u.data, v: v.data)
            if let trueNorth {
                // Correct for true north in HRRR and NAM
                direction = direction.map { ($0 - trueNorth + 360).truncatingRemainder(dividingBy: 360) }
            }
            return DataAndUnit(direction, .degreeDirection)
        })
    }

    static func oceanCurrentDirection(u: Variable?, v: Variable?) -> Self? {
        guard let u, let v else {
            return nil
        }
        return .two(.raw(u), .raw(v), { u, v, _ in
            return DataAndUnit(Meteorology.oceanCurrentDirection(u: u.data, v: v.data), .degreeDirection)
        })
    }
    
    static func windSpeedSpread(u: Variable?, v: Variable?, uSpread: Variable?, vSpread: Variable?) -> Self? {
        guard let u, let v, let uSpread, let vSpread else {
            return nil
        }
        return .four(.raw(u), .raw(v), .raw(uSpread), .raw(vSpread), {u, v, σu, σv, _ -> DataAndUnit in
            /// Calculate propagation of uncertainty. See https://en.wikipedia.org/wiki/Propagation_of_uncertainty
            /// https://www.wolframalpha.com/input?i=Simplify%5BSqrt%5BFold%5B%231%2B%232+%26%2CD%5B%5B%2F%2Fmath%3Asqrt%28U*U%2BV*V%29%2F%2F%5D%2C%7B%7B%5B%2F%2Fmath%3AU%2CV%2F%2F%5D%7D%7D%5D%5E2*%7B%5B%2F%2Fmath%3Au%2Cv%2F%2F%5D%7D%5E2%5D%5D%5D
            /// Simplify[Sqrt[Fold[#1+#2 &,D[[//math:sqrt(U*U+V*V)//],{{[//math:U,V//]}}]^2*{[//math:u,v//]}^2]]]
            /// sqrt((u^2 U^2 + v^2 V^2)/(U^2 + V^2))
            let σr: [Float] = zip(zip(u.data, v.data), zip(σu.data, σv.data)).map { arg -> Float in
                let ((u, v), (σu, σv)) = arg
                if (u * u + v * v) == 0 {
                    return 0
                }
                return sqrt((u * u * σu * σu + v * v * σv * σv) / (u * u + v * v))
            }
            return DataAndUnit(σr, .metrePerSecond)
        })
    }
    
    static func windDirectionSpread(u: Variable?, v: Variable?, uSpread: Variable?, vSpread: Variable?) -> Self? {
        guard let u, let v, let uSpread, let vSpread else {
            return nil
        }
        return .four(.raw(u), .raw(v), .raw(uSpread), .raw(vSpread), {u, v, σu, σv, _ -> DataAndUnit in
            /// https://www.wolframalpha.com/input?i=Simplify%5BSqrt%5BFold%5B%231%2B%232+%26%2CD%5B%5B%2F%2Fmath%3Aatan2%28U%2CV%29*180%2FPI+%2B+180%2F%2F%5D%2C%7B%7B%5B%2F%2Fmath%3AU%2CV%2F%2F%5D%7D%7D%5D%5E2*%7B%5B%2F%2Fmath%3Au%2Cv%2F%2F%5D%7D%5E2%5D%5D%5D
            /// Simplify[Sqrt[Fold[#1+#2 &,D[[//math:atan2(U,V)*180/PI + 180//],{{[//math:U,V//]}}]^2*{[//math:u,v//]}^2]]]
            /// (180 sqrt((u^2 V^2 + U^2 v^2)/(U^2 + V^2)^2))/π
            let σ = zip(zip(u.data, v.data), zip(σu.data, σv.data)).map { arg -> Float in
                let ((u, v), (σu, σv)) = arg
                if (u * u + v * v) == 0 {
                    return 0
                }
                return sqrt((u * u * σv * σv + v * v * σu * σu) / ((u * u + v * v) * (u * u + v * v))) * 180 / .pi
            }
            return DataAndUnit(σ, .degreeDirection)
        })
    }
}

extension TimerangeDt {
    func runningMeanReadTime(windowSeconds: Int, maximumStepSeconds: Int) -> TimerangeDt {
        let calculationDtSeconds = Swift.min(self.dtSeconds, maximumStepSeconds)
        precondition(windowSeconds % calculationDtSeconds == 0)
        precondition(dtSeconds % calculationDtSeconds == 0)
        return TimerangeDt(
            start: range.lowerBound.add(-windowSeconds),
            to: range.upperBound,
            dtSeconds: calculationDtSeconds
        )
    }
}

private extension GenericReaderBaseProtocol {
    func getEra5SoilType() async throws -> SoilTypeEra5? {
        guard let soilType = try await getStatic(type: .soilType) else {
            throw ForecastApiError.generic(message: "Could not read soil type")
        }
        guard soilType.isFinite else { return nil }
        return SoilTypeEra5(rawValue: Int(soilType))
    }
}

protocol GenericDeriverProtocol: GenericReaderOptionalProtocol {
    associatedtype Reader: GenericReaderProtocol
    
    var reader: Reader {get}
    func getDeriverMap(variable: VariableOpt) -> DerivedMapping<Reader.MixingVar>?
}

extension GenericDeriverProtocol {
    func releaseCache() {
        reader.releaseCache()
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

    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }

    var targetElevation: Float {
        reader.targetElevation
    }
    
    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }
    
    func get(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let mapping = getDeriverMap(variable: variable) else {
            return nil
        }
        return try await get(variable: mapping, time: time)
    }
    
    func prefetchData(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> Bool {
        guard let mapping = getDeriverMap(variable: variable) else {
            return false
        }
        try await prefetchData(variable: mapping, time: time)
        return true
    }
    
    fileprivate func get(mapping: DerivedMapping<Reader.MixingVar>.RawOrMapped, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        switch mapping {
        case .raw(let variable):
            return try await reader.get(variable: variable, time: time)
        case .mapped(let derivedMapping):
            return try await get(variable: derivedMapping, time: time)
        }
    }

    fileprivate func getOptional(mapping: DerivedMapping<Reader.MixingVar>.RawOrMapped?, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let mapping else {
            return nil
        }
        return try await get(mapping: mapping, time: time)
    }
    
    fileprivate func get(variable: Reader.MixingVar?, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let variable else {
            return nil
        }
        return try await reader.get(variable: variable, time: time)
    }
    
    fileprivate func get(variable: DerivedMapping<Reader.MixingVar>, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        switch variable {
        case .ensemble(let input, let reduction):
            let data = try await reduction.readTimes(time).asyncMap {
                try await reader.get(variable: input, time: $0)
            }
            return reduction.calculate(data)
        case .soilMoistureIndex(let input):
            guard let type = try await reader.getEra5SoilType() else {
                return DataAndUnit(Array(repeating: .nan, count: time.time.count), .fraction)
            }
            let moisture = try await get(mapping: input, time: time)
            return DataAndUnit(type.calculateSoilMoistureIndex(moisture.data), .fraction)
        case .direct(let variable):
            return try await reader.get(variable: variable, time: time)
        case .directShift24Hour(let variable):
            return try await reader.get(variable: variable, time: time.with(time: time.time.add(-86400)))
        case .hermiteIntervalExtrema(let variable, let minimum):
            let readTime = HermiteIntervalExtrema.readTime(output: time.time, modelDtSeconds: reader.modelDtSeconds)
            let input = try await reader.get(variable: variable, time: time.with(time: readTime))
            return DataAndUnit(HermiteIntervalExtrema.calculate(data: input.data, time: readTime, output: time.time, minimum: minimum), input.unit)
        case .runningMean(let input, let windowSeconds, let maximumStepSeconds):
            let readTime = time.time.runningMeanReadTime(windowSeconds: windowSeconds, maximumStepSeconds: maximumStepSeconds)
            let input = try await reader.get(variable: input, time: time.with(time: readTime))
            return DataAndUnit(
                input.data.slidingAverageDroppingFirstDt(
                    dt: windowSeconds / readTime.dtSeconds,
                    outputStride: time.dtSeconds / readTime.dtSeconds
                ),
                input.unit
            )
        case .one(let a, let padding, let fn):
            let a = try await get(mapping: a, time: padding.readTime(time))
            return fn(a, time)
        case .two(let a, let b, let padding, let fn):
            let inputTime = padding.readTime(time)
            let a = try await get(mapping: a, time: inputTime)
            let b = try await get(mapping: b, time: inputTime)
            return fn(a, b, time)
        case .three(let a, let b, let c, let fn):
            let a = try await get(mapping: a, time: time)
            let b = try await get(mapping: b, time: time)
            let c = try await get(mapping: c, time: time)
            return fn(a, b, c, time)
        case .four(let a, let b, let c, let d, let fn):
            let a = try await get(mapping: a, time: time)
            let b = try await get(mapping: b, time: time)
            let c = try await get(mapping: c, time: time)
            let d = try await get(mapping: d, time: time)
            return fn(a, b, c, d, time)
        case .located(let resolve):
            return try await get(variable: resolve(reader), time: time)
        case .weatherCode(cloudcover: let cloudcover, precipitation: let precipitation, convectivePrecipitation: let convectivePrecipitation, snowfallCentimeters: let snowfallCentimeters, gusts: let gusts, cape: let cape, liftedIndex: let liftedIndex, convectiveInhibition: let convectiveInhibition, boundaryLayerHeight: let boundaryLayerHeight, visibilityMeters: let visibilityMeters, categoricalFreezingRain: let categoricalFreezingRain):
            
            let cloudcover = try await get(mapping: cloudcover, time: time)
            let snowfall = try await get(mapping: snowfallCentimeters, time: time)
            let precipitation = try await reader.get(variable: precipitation, time: time)
            
            return DataAndUnit(WeatherCode.calculate(
                cloudcover: cloudcover.data,
                precipitation: precipitation.data,
                convectivePrecipitation: try await getOptional(mapping: convectivePrecipitation, time: time)?.data,
                snowfallCentimeters: snowfall.data,
                gusts: try await get(variable: gusts, time: time)?.data,
                cape: try await get(variable: cape, time: time)?.data,
                liftedIndex: try await get(variable: liftedIndex, time: time)?.data,
                convectiveInhibition: try await get(variable: convectiveInhibition, time: time)?.data,
                pblHeight: try await get(variable: boundaryLayerHeight, time: time)?.data,
                visibilityMeters: try await get(variable: visibilityMeters, time: time)?.data,
                categoricalFreezingRain: try await get(variable: categoricalFreezingRain, time: time)?.data,
                modelDtSeconds: time.dtSeconds,
                latitude: reader.modelLat), .wmoCode
            )
        }
    }
    
    fileprivate func prefetchData(mapping: DerivedMapping<Reader.MixingVar>.RawOrMapped, time: TimerangeDtAndSettings) async throws {
        switch mapping {
        case .raw(let variable):
            try await reader.prefetchData(variable: variable, time: time)
        case .mapped(let derivedMapping):
            try await prefetchData(variable: derivedMapping, time: time)
        }
    }
    
    fileprivate func prefetchData(variable: Reader.MixingVar?, time: TimerangeDtAndSettings) async throws {
        guard let variable else {
            return
        }
        return try await reader.prefetchData(variable: variable, time: time)
    }
    
    fileprivate func prefetchData(variable: DerivedMapping<Reader.MixingVar>, time: TimerangeDtAndSettings) async throws {
        switch variable {
        case .ensemble(let input, let reduction):
            for readTime in reduction.readTimes(time) {
                try await reader.prefetchData(variable: input, time: readTime)
            }
        case .soilMoistureIndex(let input):
            try await prefetchData(mapping: input, time: time)
        case .direct(let variable):
            try await prefetchData(variable: variable, time: time)
        case .directShift24Hour(let variable):
            try await prefetchData(variable: variable, time: time.with(time: time.time.add(-86400)))
        case .hermiteIntervalExtrema(let variable, _):
            let readTime = HermiteIntervalExtrema.readTime(output: time.time, modelDtSeconds: reader.modelDtSeconds)
            try await prefetchData(variable: variable, time: time.with(time: readTime))
        case .runningMean(let input, let windowSeconds, let maximumStepSeconds):
            let readTime = time.time.runningMeanReadTime(windowSeconds: windowSeconds, maximumStepSeconds: maximumStepSeconds)
            try await prefetchData(variable: input, time: time.with(time: readTime))
        case .one(let a, let padding, _):
            try await prefetchData(mapping: a, time: padding.readTime(time))
        case .two(let a, let b, let padding, _):
            let inputTime = padding.readTime(time)
            try await prefetchData(mapping: a, time: inputTime)
            try await prefetchData(mapping: b, time: inputTime)
        case .three(let a, let b, let c, _):
            try await prefetchData(mapping: a, time: time)
            try await prefetchData(mapping: b, time: time)
            try await prefetchData(mapping: c, time: time)
        case .four(let a, let b, let c, let d, _):
            try await prefetchData(mapping: a, time: time)
            try await prefetchData(mapping: b, time: time)
            try await prefetchData(mapping: c, time: time)
            try await prefetchData(mapping: d, time: time)
        case .located(let resolve):
            try await prefetchData(variable: resolve(reader), time: time)
        case .weatherCode(cloudcover: let cloudcover, precipitation: let precipitation, convectivePrecipitation: let convectivePrecipitation, snowfallCentimeters: let snowfallCentimeters, gusts: let gusts, cape: let cape, liftedIndex: let liftedIndex, convectiveInhibition: let convectiveInhibition, boundaryLayerHeight: let boundaryLayerHeight, visibilityMeters: let visibilityMeters, categoricalFreezingRain: let categoricalFreezingRain):
            try await prefetchData(mapping: cloudcover, time: time)
            try await prefetchData(mapping: snowfallCentimeters, time: time)
            try await prefetchData(variable: precipitation, time: time)
            if let convectivePrecipitation {
                try await prefetchData(mapping: convectivePrecipitation, time: time)
            }
            try await prefetchData(variable: gusts, time: time)
            try await prefetchData(variable: cape, time: time)
            try await prefetchData(variable: liftedIndex, time: time)
            try await prefetchData(variable: convectiveInhibition, time: time)
            try await prefetchData(variable: boundaryLayerHeight, time: time)
            try await prefetchData(variable: visibilityMeters, time: time)
            try await prefetchData(variable: categoricalFreezingRain, time: time)
        }
    }
}


protocol GenericDeriverOptionalProtocol: GenericReaderOptionalProtocol {
    associatedtype ReaderVariable: GenericVariableMixable
    
    var reader: any GenericReaderOptionalProtocol<ReaderVariable> {get}
    func getDeriverMap(variable: VariableOpt) -> DerivedMapping<ReaderVariable>?
}

extension GenericDeriverOptionalProtocol {
    var modelLat: Float {
        reader.modelLat
    }

    var modelLon: Float {
        reader.modelLon
    }

    var modelElevation: ElevationOrSea {
        reader.modelElevation
    }

    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }

    var targetElevation: Float {
        reader.targetElevation
    }
    
    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }
    
    func get(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let mapping = getDeriverMap(variable: variable) else {
            return nil
        }
        return try await get(variable: mapping, time: time)
    }
    
    func prefetchData(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> Bool {
        guard let mapping = getDeriverMap(variable: variable) else {
            return false
        }
        return try await prefetchData(variable: mapping, time: time)
    }
    
    fileprivate func get(variable: ReaderVariable?, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let variable else {
            return nil
        }
        return try await reader.get(variable: variable, time: time)
    }
    
    fileprivate func get(mapping: DerivedMapping<ReaderVariable>.RawOrMapped, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        switch mapping {
        case .raw(let variable):
            return try await reader.get(variable: variable, time: time)
        case .mapped(let derivedMapping):
            return try await get(variable: derivedMapping, time: time)
        }
    }

    fileprivate func getOptional(mapping: DerivedMapping<ReaderVariable>.RawOrMapped?, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let mapping else {
            return nil
        }
        return try await get(mapping: mapping, time: time)
    }
    
    
    fileprivate func get(variable: DerivedMapping<ReaderVariable>, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        switch variable {
        case .ensemble(let input, let reduction):
            var data: [DataAndUnit] = []
            for readTime in reduction.readTimes(time) {
                guard let member = try await reader.get(variable: input, time: readTime) else { return nil }
                data.append(member)
            }
            return reduction.calculate(data)
        case .soilMoistureIndex(let input):
            guard let type = try await reader.getEra5SoilType() else {
                return DataAndUnit(Array(repeating: .nan, count: time.time.count), .fraction)
            }
            guard let moisture = try await get(mapping: input, time: time) else { return nil }
            return DataAndUnit(type.calculateSoilMoistureIndex(moisture.data), .fraction)
        case .direct(let variable):
            return try await reader.get(variable: variable, time: time)
        case .directShift24Hour(let variable):
            return try await reader.get(variable: variable, time: time.with(time: time.time.add(-86400)))
        case .hermiteIntervalExtrema(let variable, let minimum):
            let readTime = HermiteIntervalExtrema.readTime(output: time.time, modelDtSeconds: reader.modelDtSeconds)
            guard let input = try await reader.get(variable: variable, time: time.with(time: readTime)) else { return nil }
            return DataAndUnit(HermiteIntervalExtrema.calculate(data: input.data, time: readTime, output: time.time, minimum: minimum), input.unit)
        case .runningMean(let input, let windowSeconds, let maximumStepSeconds):
            let readTime = time.time.runningMeanReadTime(windowSeconds: windowSeconds, maximumStepSeconds: maximumStepSeconds)
            guard let input = try await get(variable: input, time: time.with(time: readTime)) else {
                return nil
            }
            return DataAndUnit(
                input.data.slidingAverageDroppingFirstDt(
                    dt: windowSeconds / readTime.dtSeconds,
                    outputStride: time.dtSeconds / readTime.dtSeconds
                ),
                input.unit
            )
        case .one(let a, let padding, let fn):
            guard let a = try await get(mapping: a, time: padding.readTime(time)) else {
                return nil
            }
            return fn(a, time)
        case .two(let a, let b, let padding, let fn):
            let inputTime = padding.readTime(time)
            guard
                let a = try await get(mapping: a, time: inputTime),
                let b = try await get(mapping: b, time: inputTime) else {
                return nil
            }
            return fn(a, b, time)
        case .three(let a, let b, let c, let fn):
            guard
                let a = try await get(mapping: a, time: time),
                let b = try await get(mapping: b, time: time),
                let c = try await get(mapping: c, time: time) else {
                return nil
            }
            return fn(a, b, c, time)
        case .four(let a, let b, let c, let d, let fn):
            guard
                let a = try await get(mapping: a, time: time),
                let b = try await get(mapping: b, time: time),
                let c = try await get(mapping: c, time: time),
                let d = try await get(mapping: d, time: time) else {
                return nil
            }
            return fn(a, b, c, d, time)
        case .located(let resolve):
            return try await get(variable: resolve(reader), time: time)
        case .weatherCode(cloudcover: let cloudcover, precipitation: let precipitation, convectivePrecipitation: let convectivePrecipitation, snowfallCentimeters: let snowfallCentimeters, gusts: let gusts, cape: let cape, liftedIndex: let liftedIndex, convectiveInhibition: let convectiveInhibition, boundaryLayerHeight: let boundaryLayerHeight, visibilityMeters: let visibilityMeters, categoricalFreezingRain: let categoricalFreezingRain):
            
            guard
                let cloudcover = try await get(mapping: cloudcover, time: time),
                let snowfall = try await get(mapping: snowfallCentimeters, time: time),
                let precipitation = try await reader.get(variable: precipitation, time: time) else {
                return nil
            }
            
            return DataAndUnit(WeatherCode.calculate(
                cloudcover: cloudcover.data,
                precipitation: precipitation.data,
                convectivePrecipitation: try await getOptional(mapping: convectivePrecipitation, time: time)?.data,
                snowfallCentimeters: snowfall.data,
                gusts: try await get(variable: gusts, time: time)?.data,
                cape: try await get(variable: cape, time: time)?.data,
                liftedIndex: try await get(variable: liftedIndex, time: time)?.data,
                convectiveInhibition: try await get(variable: convectiveInhibition, time: time)?.data,
                pblHeight: try await get(variable: boundaryLayerHeight, time: time)?.data,
                visibilityMeters: try await get(variable: visibilityMeters, time: time)?.data,
                categoricalFreezingRain: try await get(variable: categoricalFreezingRain, time: time)?.data,
                modelDtSeconds: time.dtSeconds,
                latitude: reader.modelLat), .wmoCode
            )
        }
    }
    
    fileprivate func prefetchData(mapping: DerivedMapping<ReaderVariable>.RawOrMapped, time: TimerangeDtAndSettings) async throws -> Bool {
        switch mapping {
        case .raw(let variable):
            try await reader.prefetchData(variable: variable, time: time)
        case .mapped(let derivedMapping):
            try await prefetchData(variable: derivedMapping, time: time)
        }
    }
    
    fileprivate func prefetchData(variable: ReaderVariable?, time: TimerangeDtAndSettings) async throws -> Bool {
        guard let variable else {
            return false
        }
        return try await reader.prefetchData(variable: variable, time: time)
    }
    
    fileprivate func prefetchData(variable: DerivedMapping<ReaderVariable>, time: TimerangeDtAndSettings) async throws -> Bool {
        switch variable {
        case .ensemble(let input, let reduction):
            var available = true
            for readTime in reduction.readTimes(time) {
                let accepted = try await reader.prefetchData(variable: input, time: readTime)
                available = available && accepted
            }
            return available
        case .soilMoistureIndex(let input):
            return try await prefetchData(mapping: input, time: time)
        case .direct(let variable):
            return try await prefetchData(variable: variable, time: time)
        case .directShift24Hour(let variable):
            return try await prefetchData(variable: variable, time: time.with(time: time.time.add(-86400)))
        case .hermiteIntervalExtrema(let variable, _):
            let readTime = HermiteIntervalExtrema.readTime(output: time.time, modelDtSeconds: reader.modelDtSeconds)
            return try await prefetchData(variable: variable, time: time.with(time: readTime))
        case .runningMean(let input, let windowSeconds, let maximumStepSeconds):
            let readTime = time.time.runningMeanReadTime(windowSeconds: windowSeconds, maximumStepSeconds: maximumStepSeconds)
            return try await prefetchData(variable: input, time: time.with(time: readTime))
        case .one(let a, let padding, _):
            return try await prefetchData(mapping: a, time: padding.readTime(time))
        case .two(let a, let b, let padding, _):
            let inputTime = padding.readTime(time)
            let a = try await prefetchData(mapping: a, time: inputTime)
            let b = try await prefetchData(mapping: b, time: inputTime)
            return a && b
        case .three(let a, let b, let c, _):
            let a = try await prefetchData(mapping: a, time: time)
            let b = try await prefetchData(mapping: b, time: time)
            let c = try await prefetchData(mapping: c, time: time)
            return a && b && c
        case .four(let a, let b, let c, let d, _):
            let a = try await prefetchData(mapping: a, time: time)
            let b = try await prefetchData(mapping: b, time: time)
            let c = try await prefetchData(mapping: c, time: time)
            let d = try await prefetchData(mapping: d, time: time)
            return a && b && c && d
        case .located(let resolve):
            return try await prefetchData(variable: resolve(reader), time: time)
        case .weatherCode(cloudcover: let cloudcover, precipitation: let precipitation, convectivePrecipitation: let convectivePrecipitation, snowfallCentimeters: let snowfallCentimeters, gusts: let gusts, cape: let cape, liftedIndex: let liftedIndex, convectiveInhibition: let convectiveInhibition, boundaryLayerHeight: let boundaryLayerHeight, visibilityMeters: let visibilityMeters, categoricalFreezingRain: let categoricalFreezingRain):
            let a = try await prefetchData(mapping: cloudcover, time: time)
            let b = try await prefetchData(mapping: snowfallCentimeters, time: time)
            let c = try await prefetchData(variable: precipitation, time: time)
            if let convectivePrecipitation {
                let _ = try await prefetchData(mapping: convectivePrecipitation, time: time)
            }
            let _ = try await prefetchData(variable: gusts, time: time)
            let _ = try await prefetchData(variable: cape, time: time)
            let _ = try await prefetchData(variable: liftedIndex, time: time)
            let _ = try await prefetchData(variable: convectiveInhibition, time: time)
            let _ = try await prefetchData(variable: boundaryLayerHeight, time: time)
            let _ = try await prefetchData(variable: visibilityMeters, time: time)
            let _ = try await prefetchData(variable: categoricalFreezingRain, time: time)
            return a && b && c
        }
    }
}
