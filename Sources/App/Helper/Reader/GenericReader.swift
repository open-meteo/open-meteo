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

    func resolve(_ variable: WeatherVariable) -> MixingVar?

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

extension GenericReaderProtocol where MixingVar: GenericVariable {
    func resolve(_ variable: WeatherVariable) -> MixingVar? {
        MixingVar.fromWeather(variable)
    }
}

extension GenericReaderProtocol {
    func releaseCache() {}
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
struct GenericReader: GenericReaderProtocol {
    private let schema: ReaderSchema
    private let staticDomain: DomainRegistry?
    let modelDtSeconds: Int
    var domainRegistry: DomainRegistry { omFileSplitter.domain }

    func resolve(_ variable: WeatherVariable) -> WeatherVariable? {
        let key = variable.surfaceKey
        return schema.field(key) != nil ? key : nil
    }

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

    /// Initialise reader to read a single grid-point
    // TODO: Use decoded cached elevations for icon native domains in both initializers 
    // and getStatic(.elevation) to avoid redundant filesystem-cache access and OM reads.
    public init<Domain: GenericDomain>(domain: Domain, schema: ReaderSchema, position: Int, modelCoordinates: (latitude: Float, longitude: Float)? = nil, elevation: Float = .nan, options: GenericReaderOptions) async throws {
        try await options.validateRun(domain: domain)
        self.schema = schema
        self.staticDomain = domain.domainRegistryStatic
        self.modelDtSeconds = domain.dtSeconds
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
        self.omFileSplitter = OmFileSplitter(domain)
        self.run = options.run
    }

    /// Return nil outside the grid. A missing requested run throws during initialization.
    public init?<Domain: GenericDomain>(domain: Domain, schema: ReaderSchema, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws {
        try await options.validateRun(domain: domain)
        // check if coordinates are in domain, otherwise return nil
        let elevationFile = await domain.getStaticFile(type: .elevation)
        guard let gridpoint = try await domain.grid.findPoint(lat: lat, lon: lon, elevation: elevation, elevationFile: elevationFile, mode: mode) else {
            return nil
        }
        self.schema = schema
        self.staticDomain = domain.domainRegistryStatic
        self.modelDtSeconds = domain.dtSeconds
        self.position = gridpoint.gridpoint
        self.modelElevation = gridpoint.gridElevation
        self.targetElevation = elevation.isNaN ? gridpoint.gridElevation.numeric : elevation
        self.run = options.run

        omFileSplitter = OmFileSplitter(domain)

        (modelLat, modelLon) = domain.grid.getCoordinates(gridpoint: gridpoint.gridpoint)
    }

    /// Copernicus labels each hourly mean at the start of the hour. Evaluate half an hour
    /// earlier on the stored time axis so that e.g. 12:00 lies between the 11:00 and 12:00 means.
    func marineInterpolationTimes(_ time: TimerangeDt) -> (source: TimerangeDt, target: TimerangeDt)? {
        guard omFileSplitter.domain == .meteofrance_currents, !time.range.isEmpty else { return nil }
        let step = modelDtSeconds
        let target = time.add(-step / 2)
        // Hermite needs one sample before and two after the left bracketing sample.
        let start = target.range.lowerBound.floor(toNearest: step).add(-step)
        let lastIndex = (target.range.durationSeconds - 1) / time.dtSeconds
        let last = target.range.lowerBound.add(lastIndex * time.dtSeconds)
        let end = last.floor(toNearest: step).add(3 * step)
        return (TimerangeDt(start: start, to: end, dtSeconds: step), target)
    }

    /// Prefetch data asynchronously. At the time `read` is called, it might already by in the kernel page cache.
    func prefetchData(variable key: WeatherVariable, time: TimerangeDtAndSettings) async throws {
        guard let field = schema.field(key.surfaceKey) else { return }
        let interpolation = field.metadata(for: domainRegistry).interpolation
        guard field.supportsTimeRange(time.time, interpolation: interpolation) else { return }
        let timeRead: TimerangeDt
        if let marine = marineInterpolationTimes(time.time) {
            timeRead = marine.source
        } else if time.dtSeconds == modelDtSeconds {
            timeRead = time.time
        } else if time.dtSeconds > modelDtSeconds {
            timeRead = time.time.forAggregationTo(modelDt: modelDtSeconds, interpolation: interpolation)
        } else {
            timeRead = time.time.forInterpolationTo(modelDt: modelDtSeconds, interpolation: interpolation)
        }

        try await omFileSplitter.willNeed(variable: key.storageKey, location: position..<position + 1, level: time.ensembleMemberLevel, time: time.with(time: timeRead), run: run)
    }

    private func readRaw(key: WeatherVariable, variable: WeatherVariableMetadata, time: TimerangeDtAndSettings) async throws -> [Float] {
        return try await omFileSplitter.read(variable: key.storageKey, interpolation: variable.interpolation, location: position..<position + 1, level: time.ensembleMemberLevel, time: time, run: run)
    }
    
    /// Read data and interpolate if required
    func get(variable key: WeatherVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        guard let field = schema.field(key.surfaceKey) else {
            throw ForecastApiError.generic(message: "Unsupported field \(key.rawValue) for \(domainRegistry)")
        }
        let variable = field.metadata(for: domainRegistry)
        guard field.supportsTimeRange(time.time, interpolation: variable.interpolation) else {
            return DataAndUnit(Array(repeating: .nan, count: time.time.count), variable.unit)
        }
        if let marine = marineInterpolationTimes(time.time) {
            let data = try await readRaw(key: key, variable: variable, time: time.with(time: marine.source))
            let instantaneous = data.interpolateHermite(timeOld: marine.source, timeNew: marine.target, scalefactor: variable.scalefactor, bounds: nil)
            return DataAndUnit(instantaneous, variable.unit)
        }
        if time.dtSeconds == modelDtSeconds {
            let data = try await readRaw(key: key, variable: variable, time: time)
            return variable.scale(data: data, modelElevation: modelElevation.numeric, targetElevation: targetElevation)
        }
        let interpolationType = variable.interpolation

        if time.dtSeconds > modelDtSeconds {
            // Aggregate data
            let timeRead = time.time.forAggregationTo(modelDt: modelDtSeconds, interpolation: interpolationType)
            let data = try await readRaw(key: key, variable: variable, time: time.with(time: timeRead))
            let aggregated = data.aggregate(type: interpolationType, timeOld: timeRead, timeNew: time.time)
            return variable.scale(data: aggregated, modelElevation: modelElevation.numeric, targetElevation: targetElevation)
        }

        // Interpolate data
        let timeLow = time.time.forInterpolationTo(modelDt: modelDtSeconds, interpolation: interpolationType)
        let data = try await readRaw(key: key, variable: variable, time: time.with(time: timeLow))
        let interpolated = data.interpolate(type: interpolationType, timeOld: timeLow, timeNew: time.time, latitude: modelLat, longitude: modelLon, scalefactor: variable.scalefactor)
        return variable.scale(data: interpolated, modelElevation: modelElevation.numeric, targetElevation: targetElevation)
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        guard let staticDomain,
              let file = try await OmFileSystemManager.instance.getStaticFile(domain: staticDomain, variable: type) else {
            return nil
        }
        return try await readStaticValue(position: position, nx: omFileSplitter.nx, file: file.reader)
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
