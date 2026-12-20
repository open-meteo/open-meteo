import Foundation

/// A generic reader that caches all file system reads
final class GenericReaderCached<Domain: GenericDomain, Variable: GenericVariable>: GenericReaderProtocol where Variable: Hashable {
    private var cache: [VariableAndTime: DataAndUnit]
    let reader: GenericReader<Domain, Variable>

    /// Used as key for cache
    struct VariableAndTime: Hashable {
        let variable: Variable
        let time: TimerangeDtAndSettings
    }

    /// Elevation of the grid point
    var modelElevation: ElevationOrSea {
        return reader.modelElevation
    }

    /// The desired elevation. Used to correct temperature forecasts
    var targetElevation: Float {
        return reader.targetElevation
    }

    /// Latitude of the grid point
    var modelLat: Float {
        return reader.modelLat
    }

    /// Longitude of the grid point
    var modelLon: Float {
        return reader.modelLon
    }

    /// Domain used by the underlying reader
    var domain: Domain {
        return reader.domain
    }

    var modelDtSeconds: Int {
        return reader.modelDtSeconds
    }

    public init(reader: GenericReader<Domain, Variable>) {
        self.reader = reader
        self.cache = .init()
    }

    func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        let key = VariableAndTime(variable: variable, time: time)
        if cache.isEmpty {
            // Requests read tens of raw variables per reader. Avoid growing the table in many small steps.
            cache.reserveCapacity(Self.initialCapacity)
        } else if let value = cache[key] {
            return value
        }
        let data = try await reader.get(variable: variable, time: time)
        cache[key] = data
        return data
    }

    /// Capacity reserved on the first read
    static var initialCapacity: Int { 48 }

    /// Free all cached series. Called once a location is written to keep memory low for requests with many locations
    func releaseCache() {
        cache.removeAll()
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.getStatic(type: type)
    }

    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws {
        try await reader.prefetchData(variable: variable, time: time)
    }
}
