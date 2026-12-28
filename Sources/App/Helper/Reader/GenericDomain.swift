import Foundation
import OmFileFormat
import Vapor

/**
 Generic domain that is required for the reader
 */
protocol GenericDomain: Sendable {
    /// The grid definition. Could later be replaced with a more generic implementation
    var grid: any Gridable { get }

    /// Domain name used as data directory
    var domainRegistry: DomainRegistry { get }

    /// Domain which is used for static files. E.g. 15minutes domains refer to the 1-hourly domain
    var domainRegistryStatic: DomainRegistry? { get }

    /// Time resoltuion of the deomain. 3600 for hourly, 10800 for 3-hourly
    var dtSeconds: Int { get }

    /// How often a domain is updated in seconds. `3600` for updates every hour
    var updateIntervalSeconds: Int { get }

    /// If present, the timerange that is available in a master file
    var masterTimeRange: Range<Timestamp>? { get }

    /// The time length of each compressed time series file
    var omFileLength: Int { get }
    
    /// Number of ensemble members, including control. Default 1
    var countEnsembleMember: Int { get }
    
    /// Whether or not to generate the full run database in ./data_run
    var generateFullRun: Bool { get }
    
    /// Whether to generate regular database ./data
    var generateTimeSeries: Bool { get }

    /// Whether metadata exists for the requested run. Invalid metadata must throw.
    func isRunAvailable(run: Timestamp) async throws -> Bool
}

extension GenericDomain {
    func isRunAvailable(run: Timestamp) async throws -> Bool {
        try await domainRegistry.getFullRunMeta(run: run) != nil
    }

    var generateFullRun: Bool {
        return countEnsembleMember == 1
    }
    
    var generateTimeSeries: Bool {
        return true
    }
    
    var dtHours: Int { dtSeconds / 3600 }

    /// Temporary directory to download data
    var downloadDirectory: String {
        return "\(OpenMeteo.tempDirectory)download-\(domainRegistry.rawValue)/"
    }
    
    /// Temporary directory to download data
    var dataRunDirectory: String? {
        guard let dataRunDirectory = OpenMeteo.dataRunDirectory else {
            return nil
        }
        return "\(dataRunDirectory)\(domainRegistry.rawValue)/"
    }

    /// Static elevation and soil fields may be shared across model resolutions.
    func getStaticFile(type: ReaderStaticVariable) async -> (any OmFileReaderArrayProtocol<Float>)? {
        guard let domainRegistryStatic else { return nil }
        return try? await OmFileSystemManager.instance.getStaticFile(domain: domainRegistryStatic, variable: type)?.reader
    }

    /// Meta JSON for time-series data
    func getMetaJson() async throws -> ModelUpdateMetaJson? {
        return try await OmFileSystemManager.instance.get(
            file: ModelUpdateMetaFile(domain: self.domainRegistry)
        )
    }
    
    func getLatestFullRun() async throws -> Timestamp? {
        return try await OmFileSystemManager.instance.get(
            file: FullRunMetaFile.latest(self.domainRegistry)
        )?.reference_time.toTimestamp()
    }

    /// Filename of the surface elevation file
    var surfaceElevationFileOm: OmFileType {
        .staticFile(domain: domainRegistryStatic ?? domainRegistry, variable: .elevation)
    }

    var soilTypeFileOm: OmFileType {
        .staticFile(domain: domainRegistryStatic ?? domainRegistry, variable: .soilType)
    }
}

/**
 Generic variable for the reader implementation
 */
protocol GenericVariable: GenericVariableMixable, WeatherFieldProviding, Hashable {
    /// Resolve a stored dependency against this particular model schema.
    static func fromWeather(_ variable: WeatherVariable) -> Self?
}

protocol WeatherFieldProviding: Sendable {
    var weatherField: WeatherField { get }
}

extension WeatherFieldProviding {
    var omFileName: (file: String, level: Int) { weatherField.omFileName }
    var scalefactor: Float { weatherField.metadata.scalefactor }
    var omCompression: OmCompressionType { weatherField.metadata.omCompression }
    var interpolation: ReaderInterpolation { weatherField.metadata.interpolation }
    var unit: SiUnit { weatherField.metadata.unit }
    var isElevationCorrectable: Bool { weatherField.metadata.isElevationCorrectable }
    var storePreviousForecast: Bool { weatherField.metadata.storePreviousForecast }
    func supportsTimeRange(_ time: TimerangeDt) -> Bool {
        let field = weatherField
        return field.supportsTimeRange(time, interpolation: field.metadata.interpolation)
    }
}

enum ReaderInterpolation: Sendable {
    /// Simple linear interpolation
    case linear

    /// Interpolate 0-360° values
    case linearDegrees

    /// Hermite interpolation for more smooth interpolation for temperature
    case hermite(bounds: ClosedRange<Float>?)

    /// Solar fluxes are properly backwards averaged during model run time. Always be the case with weather models
    case solar_backwards_averaged

    /// Solar flux is backwards averaged, but values after missing values are not averaged correctly.
    /// This happens with satellite data and missing time steps
    case solar_backwards_missing_not_averaged

    /// Direct horizontal flux uses the Meinel profile. The two cases preserve
    /// the same model and satellite gap semantics as the solar modes above.
    case solar_direct_backwards_averaged
    case solar_direct_backwards_missing_not_averaged

    /// Take the next hour, and devide by `dt` to preserve sums like precipitation
    case backwards_sum

    /// Maximum over preceding intervals; replicate backwards when interpolating finer output.
    case backwards_max

    /// Replicate value backwards. E.g. min/max of previous hours
    case backwards

    /// How many timesteps on the left and right side are used for interpolation
    var padding: Int {
        switch self {
        case .linear, .linearDegrees:
            return 1
        case .hermite:
            return 2
        case .solar_backwards_averaged, .solar_backwards_missing_not_averaged,
             .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged:
            return 2
        case .backwards_sum, .backwards_max, .backwards:
            return 1
        }
    }

    var bounds: ClosedRange<Float>? {
        switch self {
        case .hermite(let bounds):
            return bounds
        default:
            return nil
        }
    }
}
