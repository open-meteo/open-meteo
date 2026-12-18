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

    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }

    var targetElevation: Float {
        reader.targetElevation
    }
    
    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }
    
    func getPrepared(variable: VariableOpt, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
        guard let mapping = getDeriverMap(variable: variable) else { return nil }
        return prepare(mapping, time: time, in: context)
    }

    private func prepare(_ input: DerivedMapping<Reader.MixingVar>.RawOrMapped, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        switch input {
        case .raw(let variable):
            return reader.getPrepared(variable: variable, time: time, in: context)
        case .mapped(let mapping):
            return prepare(mapping, time: time, in: context)
        }
    }

    func prepare(_ mapping: DerivedMapping<Reader.MixingVar>, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        switch mapping {
        case .ensemble(let input, let reduction):
            let members = reduction.members.map {
                reader.getPrepared(variable: input, time: time.with(ensembleMember: $0), in: context)
            }
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in
                try await reduction.calculate(members.asyncMap { try await read($0) })
            }
        case .soilMoistureIndex(let input):
            let moisture = prepare(input, time: time, in: context)
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in
                guard let type = try await reader.getEra5SoilType() else {
                    return DataAndUnit(Array(repeating: .nan, count: time.time.count), .fraction)
                }
                return try await DataAndUnit(type.calculateSoilMoistureIndex(read(moisture).data), .fraction)
            }
        case .direct(let variable):
            return reader.getPrepared(variable: variable, time: time, in: context)
        case .directShift24Hour(let variable):
            return reader.getPrepared(variable: variable, time: time.with(time: time.time.add(-86400)), in: context).map(time: time.time) { $0 }
        case .hermiteIntervalExtrema(let variable, let minimum):
            let readTime = HermiteIntervalExtrema.readTime(output: time.time, modelDtSeconds: reader.modelDtSeconds)
            return reader.getPrepared(variable: variable, time: time.with(time: readTime), in: context).map(time: time.time) { input in
                DataAndUnit(HermiteIntervalExtrema.calculate(data: input.data, time: readTime, output: time.time, minimum: minimum), input.unit)
            }
        case .runningMean(let input, let windowSeconds, let maximumStepSeconds):
            let readTime = time.time.runningMeanReadTime(windowSeconds: windowSeconds, maximumStepSeconds: maximumStepSeconds)
            return reader.getPrepared(variable: input, time: time.with(time: readTime), in: context).map(time: time.time) { input in
                DataAndUnit(input.data.slidingAverageDroppingFirstDt(
                    dt: windowSeconds / readTime.dtSeconds,
                    outputStride: time.dtSeconds / readTime.dtSeconds
                ), input.unit)
            }
        case .one(let a, let padding, let fn):
            return prepare(a, time: padding.readTime(time), in: context).map(time: time.time) { fn($0, time) }
        case .two(let a, let b, let padding, let fn):
            let inputTime = padding.readTime(time)
            let a = prepare(a, time: inputTime, in: context)
            let b = prepare(b, time: inputTime, in: context)
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in try await fn(read(a), read(b), time) }
        case .three(let a, let b, let c, let fn):
            let a = prepare(a, time: time, in: context)
            let b = prepare(b, time: time, in: context)
            let c = prepare(c, time: time, in: context)
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in try await fn(read(a), read(b), read(c), time) }
        case .four(let a, let b, let c, let d, let fn):
            let a = prepare(a, time: time, in: context)
            let b = prepare(b, time: time, in: context)
            let c = prepare(c, time: time, in: context)
            let d = prepare(d, time: time, in: context)
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in try await fn(read(a), read(b), read(c), read(d), time) }
        case .weatherCode(let cloud, let precipitation, let convective, let snow, let gusts, let cape, let liftedIndex, let inhibition, let boundary, let visibility, let freezingRain):
            let cloud = prepare(cloud, time: time, in: context)
            let snow = prepare(snow, time: time, in: context)
            let precip = reader.getPrepared(variable: precipitation, time: time, in: context)
            let convective = convective.map { prepare($0, time: time, in: context) }
            let gusts = gusts.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let cape = cape.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let liftedIndex = liftedIndex.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let inhibition = inhibition.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let boundary = boundary.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let visibility = visibility.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let freezingRain = freezingRain.map { reader.getPrepared(variable: $0, time: time, in: context) }
            let latitude = reader.modelLat
            return PreparedRead(time: time.time, members: time.ensemble.count) { read in
                try await DataAndUnit(WeatherCode.calculate(
                    cloudcover: read(cloud).data,
                    precipitation: read(precip).data,
                    convectivePrecipitation: read(convective)?.data,
                    snowfallCentimeters: read(snow).data,
                    gusts: read(gusts)?.data,
                    cape: read(cape)?.data,
                    liftedIndex: read(liftedIndex)?.data,
                    convectiveInhibition: read(inhibition)?.data,
                    pblHeight: read(boundary)?.data,
                    visibilityMeters: read(visibility)?.data,
                    categoricalFreezingRain: read(freezingRain)?.data,
                    modelDtSeconds: time.dtSeconds,
                    latitude: latitude
                ), .wmoCode)
            }
        }
    }
}
