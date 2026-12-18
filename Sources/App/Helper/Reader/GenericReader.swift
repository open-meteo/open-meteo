import Foundation
import OmFileFormat
import Vapor

protocol GenericReaderBaseProtocol: SpatialPositionProvider {
    var modelLat: Float { get }
    var modelLon: Float { get }
    var modelElevation: ElevationOrSea { get }
    var targetElevation: Float { get }
    var modelDtSeconds: Int { get }
    func getStatic(type: ReaderStaticVariable) async throws -> Float?
}

extension GenericReaderBaseProtocol {
    var resolvedTargetElevation: Float {
        targetElevation.isFinite ? targetElevation : modelElevation.numeric
    }
}

/// Requirements to the reader in order to mix. Could be a GenericReaderDerived or just GenericReader
protocol GenericReaderProtocol: GenericReaderBaseProtocol {
    associatedtype MixingVar: GenericVariableMixable

    func getPrepared(variable: MixingVar, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead
}

protocol GenericReaderOptionalProtocol<VariableOpt>: GenericReaderBaseProtocol {
    associatedtype VariableOpt: GenericVariableMixable

    func getPrepared(variable: VariableOpt, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead?
}

extension GenericReaderOptionalProtocol {
    func getPrepared(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> PreparedRead? {
        let context = ReadBatch()
        let read = getPrepared(variable: variable, time: time, in: context)
        try await context.prepare()
        return read
    }

    func get(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        try await getPrepared(variable: variable, time: time)?.getSingle()
    }
}

extension GenericReaderProtocol {
    func getPrepared(variable: MixingVar, time: TimerangeDtAndSettings) async throws -> PreparedRead {
        let context = ReadBatch()
        let read = getPrepared(variable: variable, time: time, in: context)
        try await context.prepare()
        return read
    }

    /// Convenience for single reads outside the response pipeline.
    func get(variable: MixingVar, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        try await getPrepared(variable: variable, time: time).getSingle()
    }

    /// Try to initialise a given variable from a string
    static func variableFromString(_ string: String) -> MixingVar? {
        guard let variable = MixingVar(rawValue: string) else {
            return nil
        }
        return variable
    }
}

/// The controller selects a deterministic series or a complete ensemble before building the graph.
enum EnsembleSelection: Hashable, Sendable {
    case none
    case all(Int)
    case separateFiles(Int)

    var count: Int {
        switch self {
        case .none: return 1
        case .all(let count), .separateFiles(let count): return count
        }
    }
}

struct TimerangeDtAndSettings: Hashable, Sendable {
    let time: TimerangeDt
    /// Member stored in separate files
    let ensembleMember: Int
    let ensemble: EnsembleSelection

    let previousDay: Int

    /// Combine the cached read settings once. Equality still compares every field.
    func hash(into hasher: inout Hasher) {
        hasher.combine(hashInput)
    }

    var hashInput: Int {
        let start = time.range.lowerBound.timeIntervalSince1970
        let end = time.range.upperBound.timeIntervalSince1970
        let members = ensembleMember &+ ((ensemble.count &- 1) &<< 16) &+ (previousDay &<< 32)
        // A large odd multiplier separates nearby ranges whose bounds move in whole time steps.
        return start
            &+ (end &* 0x1e37_79b9_7f4a_7c15)
            &+ (time.dtSeconds &* 131)
            &+ (members &<< 20)
    }

    var dtSeconds: Int {
        time.dtSeconds
    }

    var range: Range<Timestamp> {
        time.range
    }

    func with(start: Timestamp) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: time.with(start: start), ensembleMember: ensembleMember, ensemble: ensemble, previousDay: previousDay)
    }

    func with(time: TimerangeDt? = nil, ensembleMember: Int? = nil) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: time ?? self.time, ensembleMember: ensembleMember ?? self.ensembleMember, ensemble: ensemble, previousDay: previousDay)
    }

    func with(dtSeconds: Int) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: time.with(dtSeconds: dtSeconds), ensembleMember: ensembleMember, ensemble: ensemble, previousDay: previousDay)
    }
}

extension TimerangeDt {
    func toSettings(ensembleMember: Int? = nil, previousDay: Int? = nil, ensemble: EnsembleSelection = .none) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: self, ensembleMember: ensembleMember ?? 0, ensemble: ensemble, previousDay: previousDay ?? 0)
    }
}

enum ReaderStaticVariable {
    case soilType
    case elevation
}

/**
 Generic reader implementation that resolves a grid point and interpolates data.
 Corrects elevation
 */
struct GenericReader<Domain: GenericDomain, Variable: GenericVariable>: GenericReaderProtocol {
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        visit(omFileSplitter, position)
    }

    /// Reference to the domain object
    let domain: Domain

    /// Grid index in data files
    let position: Int

    /// Elevation of the grid point
    let modelElevation: ElevationOrSea

    /// The desired elevation. Used to correct temperature forecasts
    let targetElevation: Float

    /// Latitude of the output cell, or the grid point when not remapped.
    let modelLat: Float

    /// Longitude of the output cell, or the grid point when not remapped.
    let modelLon: Float

    /// If set, use new data files
    let omFileSplitter: OmFileSplitter
    
    /// Selected and validated at initialization; shared by every read from this reader.
    let run: IsoDateTime?

    var modelDtSeconds: Int {
        return domain.dtSeconds
    }

    /// Initialise reader to read a single grid-point
    // TODO: Use decoded cached elevations for icon native domains in both initializers 
    // and getStatic(.elevation) to avoid redundant filesystem-cache access and OM reads.
    public init(domain: Domain, position: Int, modelCoordinates: (latitude: Float, longitude: Float)? = nil, elevation: Float = .nan, options: GenericReaderOptions, fileSystem: OmFileSystemManager? = nil) async throws {
        try await options.validateRun(domain: domain)
        self.domain = domain
        self.position = position
        if let elevationFile = await domain.getStaticFile(type: .elevation) {
            self.modelElevation = try await domain.grid.readElevation(gridpoint: position, elevationFile: elevationFile)
        } else {
            self.modelElevation = .noData
        }
        // Mixed sources share a target elevation; standalone grid-point reads use model terrain.
        self.targetElevation = elevation.isNaN ? self.modelElevation.numeric : elevation
        let coords = modelCoordinates ?? domain.grid.getCoordinates(gridpoint: position)
        self.modelLat = coords.latitude
        self.modelLon = coords.longitude
        self.omFileSplitter = OmFileSplitter(domain, fileSystem: fileSystem)
        self.run = options.run
    }

    /// Return nil outside the grid. A missing requested run throws during initialization.
    public init?(domain: Domain, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws {
        try await options.validateRun(domain: domain)
        // check if coordinates are in domain, otherwise return nil
        let elevationFile = await domain.getStaticFile(type: .elevation)
        guard let gridpoint = try await domain.grid.findPoint(lat: lat, lon: lon, elevation: elevation, elevationFile: elevationFile, mode: mode) else {
            return nil
        }
        self.domain = domain
        self.position = gridpoint.gridpoint
        self.modelElevation = gridpoint.gridElevation
        self.targetElevation = elevation.isNaN ? gridpoint.gridElevation.numeric : elevation
        self.run = options.run

        omFileSplitter = OmFileSplitter(domain)

        (modelLat, modelLon) = domain.grid.getCoordinates(gridpoint: gridpoint.gridpoint)
    }

    private func sourceTime(variable: Variable, time: TimerangeDtAndSettings) -> TimerangeDtAndSettings {
        guard time.dtSeconds != domain.dtSeconds else { return time }
        let range = time.dtSeconds > domain.dtSeconds ?
            time.time.forAggregationTo(modelDt: domain.dtSeconds, interpolation: variable.interpolation) :
            time.time.forInterpolationTo(modelDt: domain.dtSeconds, interpolation: variable.interpolation)
        return time.with(time: range)
    }

    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        getPrepared(variable: variable, time: time) { source in
            register(variable: variable, time: source, in: context)
        }
    }

    func register(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> NativeRead {
        let registry = domain.domainRegistry
        let input = context.register(time: time.time, members: time.ensemble.count) { [omFileSplitter, position, run] range, members in
            let plan = try await omFileSplitter.prepare(variable: variable.omFileName.file, position: position, members: members, time: time.with(time: range), run: run)
            return { try await plan.read(domain: registry, position: position, interpolation: variable.interpolation) }
        }
        context.native.spatial?.add(input, position: position, splitter: omFileSplitter, variable: variable.omFileName.file, time: time, run: run)
        return input
    }

    private enum PreparedReadInput {
        case series(NativeRead)
        case files([NativeRead])

        func get(time: TimerangeDt, member: Int) async throws -> [Float] {
            switch self {
            case .series(let input):
                return try await input.get(time: time, member: member)
            case .files(let inputs):
                guard inputs.indices.contains(member) else {
                    throw ForecastApiError.generic(message: "Invalid prepared ensemble member")
                }
                return try await inputs[member].get(time: time)
            }
        }
    }

    /// Merge native inputs before any consumer-specific interpolation, aggregation or scaling.
    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, sourceRead: (TimerangeDtAndSettings) -> NativeRead) -> PreparedRead {
        guard time.ensemble.count > 0 else {
            return PreparedRead(time: time.time) { throw ForecastApiError.generic(message: "Invalid ensemble size") }
        }
        guard variable.supportsTimeRange(time.time) else {
            return PreparedRead(time: time.time, members: time.ensemble.count) { _ in DataAndUnit(Array(repeating: .nan, count: time.time.count), variable.unit) }
        }
        let source = sourceTime(variable: variable, time: time)
        let input: PreparedReadInput
        if case .separateFiles(let count) = source.ensemble {
            // GloFAS has one OM file per member. Only the native leaves fan out.
            input = .files((0..<count).map { member in
                sourceRead(source.time.toSettings(ensembleMember: member, previousDay: source.previousDay))
            })
        } else {
            input = .series(sourceRead(source))
        }
        return PreparedRead.source(time: time.time, members: time.ensemble.count) { member in
            var data = try await input.get(time: source.time, member: member)
            if time.dtSeconds > domain.dtSeconds {
                data = data.aggregate(type: variable.interpolation, timeOld: source.time, timeNew: time.time)
            } else if time.dtSeconds < domain.dtSeconds {
                data = data.interpolate(type: variable.interpolation, timeOld: source.time, timeNew: time.time, latitude: modelLat, longitude: modelLon, scalefactor: variable.scalefactor)
            }
            return scale(data: data, isElevationCorrectable: variable.isElevationCorrectable, unit: variable.unit)
        }
    }

    /// Scale and apply elevation correction. Must be done after temporal interpolation to preserve scaling
    private func scale(data: consuming [Float], isElevationCorrectable: Bool, unit: SiUnit) -> DataAndUnit {
        if unit == .pascal {
            return DataAndUnit(data.map({ $0 / 100 }), .hectopascal)
        }

        if isElevationCorrectable && unit == .celsius && !modelElevation.numeric.isNaN && !targetElevation.isNaN && targetElevation != modelElevation.numeric {
            for i in data.indices {
                // correct temperature by 0.65° per 100 m elevation
                data[i] += (modelElevation.numeric - targetElevation) * 0.0065
            }
        }
        return DataAndUnit(data, unit)
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        guard let file = await domain.getStaticFile(type: type) else {
            return nil
        }
        return try await domain.grid.readFromStaticFile(gridpoint: position, file: file)
    }
}

extension TimerangeDt {
    /// Expand the time range for interpolation
    func forAggregationTo(modelDt: Int, interpolation: ReaderInterpolation) -> TimerangeDt {
        switch interpolation {
        case .linear, .linearDegrees, .hermite:
            return self.with(dtSeconds: modelDt)
        case .solar_backwards_averaged, .solar_backwards_missing_not_averaged,
             .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged, .backwards_sum, .backwards_max, .backwards:
            // Need to read previous timesteps to sum/average the correct value
            let steps = dtSeconds / modelDt
            let backSeconds = -1 * modelDt * (steps - 1)
            return self.with(dtSeconds: modelDt).with(start: range.lowerBound.add(backSeconds))
        }
    }

    /// Adjust time for interpolation. E.g. Reads a bit more data for hermite interpolation
    func forInterpolationTo(modelDt: Int, interpolation: ReaderInterpolation) -> TimerangeDt {
        // Solar Hermite interpolation aligns the centres of the source and target intervals.
        let shift: Int
        switch interpolation {
        case .solar_backwards_averaged, .solar_backwards_missing_not_averaged,
             .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged:
            shift = modelDt / 2 - dtSeconds / 2
        default:
            shift = 0
        }
        let start = range.lowerBound.add(shift).floor(toNearest: modelDt).add(-modelDt * (interpolation.padding - 1))
        let end = range.upperBound.add(shift).ceil(toNearest: modelDt).add(modelDt * interpolation.padding)
        return TimerangeDt(start: start, to: end, dtSeconds: modelDt)
    }
}
