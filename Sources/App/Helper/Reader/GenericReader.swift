import Foundation
import OmFileFormat
import Vapor

protocol GenericReaderBaseProtocol {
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

    func get(variable: MixingVar, time: TimerangeDtAndSettings) async throws -> DataAndUnit
    func prefetchData(variable: MixingVar, time: TimerangeDtAndSettings) async throws

    /// Free data cached by this reader. Later reads load it again
    func releaseCache()
}

protocol GenericReaderOptionalProtocol<VariableOpt>: GenericReaderBaseProtocol {
    associatedtype VariableOpt: GenericVariableMixable

    func get(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> DataAndUnit?
    func prefetchData(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> Bool

    /// Free data cached by this reader. Later reads load it again
    func releaseCache()
}

extension GenericReaderOptionalProtocol {
    func releaseCache() {}
}

extension GenericReaderProtocol {
    func releaseCache() {}

    /// Try to initialise a given variable from a string
    static func variableFromString(_ string: String) -> MixingVar? {
        guard let variable = MixingVar(rawValue: string) else {
            return nil
        }
        return variable
    }
}

/**
 Each call to `get` or `prefetch` is accompanied by time, ensemble member and previous day information
 */
struct TimerangeDtAndSettings: Hashable  {
    let time: TimerangeDt
    /// Member stored in separate files
    let ensembleMember: Int
    /// Member stored as an additional dimension int the same file
    let ensembleMemberLevel: Int

    let previousDay: Int

    /// Combine the cached read settings once. Equality still compares every field.
    func hash(into hasher: inout Hasher) {
        hasher.combine(hashInput)
    }

    var hashInput: Int {
        let start = time.range.lowerBound.timeIntervalSince1970
        let end = time.range.upperBound.timeIntervalSince1970
        let members = ensembleMember &+ (ensembleMemberLevel &<< 16) &+ (previousDay &<< 32)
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
        return TimerangeDtAndSettings(time: time.with(start: start), ensembleMember: ensembleMember, ensembleMemberLevel: ensembleMemberLevel, previousDay: previousDay)
    }

    func with(time: TimerangeDt? = nil, ensembleMember: Int? = nil) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: time ?? self.time, ensembleMember: ensembleMember ?? self.ensembleMember, ensembleMemberLevel: ensembleMemberLevel, previousDay: previousDay)
    }

    func with(dtSeconds: Int) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: time.with(dtSeconds: dtSeconds), ensembleMember: ensembleMember, ensembleMemberLevel: ensembleMemberLevel, previousDay: previousDay)
    }
}

extension TimerangeDt {
    func toSettings(ensembleMember: Int? = nil, previousDay: Int? = nil, ensembleMemberLevel: Int? = nil) -> TimerangeDtAndSettings {
        return TimerangeDtAndSettings(time: self, ensembleMember: ensembleMember ?? 0, ensembleMemberLevel: ensembleMemberLevel ?? 0, previousDay: previousDay ?? 0)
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
    public init(domain: Domain, position: Int, modelCoordinates: (latitude: Float, longitude: Float)? = nil, elevation: Float = .nan, options: GenericReaderOptions) async throws {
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
        self.omFileSplitter = OmFileSplitter(domain, decodedChunks: options.decodedChunks)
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

        omFileSplitter = OmFileSplitter(domain, decodedChunks: options.decodedChunks)

        (modelLat, modelLon) = domain.grid.getCoordinates(gridpoint: gridpoint.gridpoint)
    }

    /// Prefetch data asynchronously. At the time `read` is called, it might already by in the kernel page cache.
    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws {
        guard variable.supportsTimeRange(time.time) else { return }
        if time.dtSeconds == domain.dtSeconds {
            try await omFileSplitter.willNeed(variable: variable.omFileName.file, location: position..<position + 1, level: time.ensembleMemberLevel, time: time, run: run)
            return
        }

        let interpolationType = variable.interpolation
        let timeRead = time.dtSeconds > domain.dtSeconds ?
            time.time.forAggregationTo(modelDt: domain.dtSeconds, interpolation: interpolationType) :
            time.time.forInterpolationTo(modelDt: domain.dtSeconds, interpolation: interpolationType)

        try await omFileSplitter.willNeed(variable: variable.omFileName.file, location: position..<position + 1, level: time.ensembleMemberLevel, time: time.with(time: timeRead), run: run)
    }

    /// Read. Returns nil if the domain does not store this variable for the requested time
    private func readRaw(variable: Variable, time: TimerangeDtAndSettings) async throws -> [Float]? {
        return try await omFileSplitter.readIfPresent(variable: variable, location: position..<position + 1, level: time.ensembleMemberLevel, time: time, run: run)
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

    /// Read data and interpolate if required
    func readAndInterpolate(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        guard variable.supportsTimeRange(time.time) else {
            return DataAndUnit(Array(repeating: .nan, count: time.time.count), variable.unit)
        }
        /// Interpolation, aggregation and scaling keep NaN. Skip them if there is no data at all
        var missing: DataAndUnit {
            DataAndUnit([Float](repeating: .nan, count: time.time.count), variable.unit == .pascal ? .hectopascal : variable.unit)
        }
        if time.dtSeconds == domain.dtSeconds {
            guard let data = try await readRaw(variable: variable, time: time) else {
                return missing
            }
            return scale(data: data, isElevationCorrectable: variable.isElevationCorrectable, unit: variable.unit)
        }
        let interpolationType = variable.interpolation

        if time.dtSeconds > domain.dtSeconds {
            // Aggregate data
            let timeRead = time.time.forAggregationTo(modelDt: domain.dtSeconds, interpolation: interpolationType)
            guard let data = try await readRaw(variable: variable, time: time.with(time: timeRead)) else {
                return missing
            }
            let aggregated = data.aggregate(type: interpolationType, timeOld: timeRead, timeNew: time.time)
            return scale(data: aggregated, isElevationCorrectable: variable.isElevationCorrectable, unit: variable.unit)
        }

        // Interpolate data
        let timeLow = time.time.forInterpolationTo(modelDt: domain.dtSeconds, interpolation: interpolationType)
        guard let data = try await readRaw(variable: variable, time: time.with(time: timeLow)) else {
            return missing
        }
        let interpolated = data.interpolate(type: interpolationType, timeOld: timeLow, timeNew: time.time, latitude: modelLat, longitude: modelLon, scalefactor: variable.scalefactor)
        return scale(data: interpolated, isElevationCorrectable: variable.isElevationCorrectable, unit: variable.unit)
    }

    func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        return try await readAndInterpolate(variable: variable, time: time)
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
