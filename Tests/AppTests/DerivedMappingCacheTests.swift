import Foundation
import Testing
@testable import App

@Suite struct DerivedMappingCacheTests {
    private struct LocationReader<Variable: GenericVariable>: GenericReaderProtocol {
        typealias MixingVar = Variable
        let modelLat: Float
        let modelLon: Float
        let modelElevation: ElevationOrSea
        let targetElevation: Float
        let modelDtSeconds = 3600

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
        func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws {}
        func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
            let seed = variable.rawValue.utf8.reduce(0) { $0 &+ Int($1) }
            let data = (0..<time.time.count).map { i -> Float in
                switch variable.rawValue {
                case "temperature_2m":
                    // Both signs, so that snowfall corrections change the result
                    return Float(i % 4) * 3 - 4
                case "shortwave_radiation":
                    return Float(200 + 50 * i)
                case "diffuse_radiation":
                    return Float(80 + 10 * i)
                default:
                    return Float((seed &+ 7 * i) % 23) + 1
                }
            }
            return DataAndUnit(data, variable.unit)
        }
    }

    private typealias Reader = LocationReader<HrrrSurfaceVariable>

    /// Locations differ in coordinates and elevation; the last two differ from the model elevation by more than 100 m.
    private let locations: [Reader] = [
        Reader(modelLat: 40, modelLon: -100, modelElevation: .elevation(500), targetElevation: 520),
        Reader(modelLat: 47.5, modelLon: -80, modelElevation: .elevation(20), targetElevation: 60),
        Reader(modelLat: 35, modelLon: -115, modelElevation: .elevation(300), targetElevation: 1500),
        Reader(modelLat: 44, modelLon: -110, modelElevation: .elevation(2000), targetElevation: 1200),
    ]

    private let variables = [
        "temperature_2m", "surface_pressure", "sunshine_duration", "direct_normal_irradiance", "direct_radiation",
        "et0_fao_evapotranspiration", "global_tilted_irradiance", "shortwave_radiation_instant",
        "snowfall_water_equivalent", "rain", "snowfall", "wind_direction_10m", "wind_speed_10m", "dew_point_2m",
        "weather_code", "is_day", "precipitation", "uv_index"
    ]

    private var time: TimerangeDtAndSettings {
        .init(time: TimerangeDt(start: Timestamp(2026, 6, 21, 12), nTime: 6, dtSeconds: 3600), ensembleMember: 0, ensembleMemberLevel: 0, previousDay: 0)
    }

    private func sameValues(_ a: DataAndUnit?, _ b: DataAndUnit?) -> Bool {
        guard let a, let b else {
            return a == nil && b == nil
        }
        return a.unit == b.unit && a.data.map(\.bitPattern) == b.data.map(\.bitPattern)
    }

    /// Mappings shared between locations must give the same values as mappings built for each location.
    @Test(arguments: [DomainRegistry.ncep_gfs013, .ncep_hrrr_conus, .meteofrance_arome_france_hd, .kma_gdps])
    func sharedMappingsMatchPerLocationMappings(domain: DomainRegistry) async throws {
        let options = try GenericReaderOptions()
        let cache = VariableHourlyMappingCache()
        var resultsByVariable = [String: [DataAndUnit?]]()
        for location in locations {
            let deriver = VariableHourlyDeriver(reader: location, options: options, domainRegistry: domain, mappingCache: cache)
            let alone = VariableHourlyDeriver(reader: location, options: options, domainRegistry: domain, mappingCache: nil)
            for name in variables {
                let variable = try #require(ForecastVariable(rawValue: name))
                let expected = try await alone.get(variable: variable, time: time)
                #expect(try await deriver.prefetchData(variable: variable, time: time) == (expected != nil))
                let result = try await deriver.get(variable: variable, time: time)
                #expect(sameValues(result, expected), "\(name) at \(location.modelLat) \(location.modelLon) for \(domain)")
                resultsByVariable[name, default: []].append(result)
            }
        }
        // Location-dependent variables must differ between locations, or the test does not test anything.
        // Note: with default tilt == 0, `global_tilted_irradiance` delegates to `shortwave_radiation` directly.
        for name in ["surface_pressure", "sunshine_duration", "direct_normal_irradiance", "et0_fao_evapotranspiration", "shortwave_radiation_instant", "snowfall_water_equivalent"] {
            let results = try #require(resultsByVariable[name])
            #expect(!sameValues(results[0], results[2]), "\(name) for \(domain)")
        }
    }

    @Test func mappingsAreSharedPerElevationCorrection() throws {
        let options = try GenericReaderOptions()
        let cache = VariableHourlyMappingCache()
        let builds = BuildCounter()
        for location in locations {
            let deriver = VariableHourlyDeriver(reader: location, options: options, domainRegistry: .ncep_gfs013, mappingCache: cache)
            _ = deriver.getDeriverMap(variable: try #require(ForecastVariable(rawValue: "snowfall_water_equivalent")))
        }
        // Two tables: locations with a small and with a large elevation difference
        for correctsElevation in [false, true] {
            let table = cache.table(reader: Reader.self, configuration: .init(domain: .ncep_gfs013, correctsElevation: correctsElevation))
            let mapping = table.mapping(for: .surface(.snowfall_water_equivalent)) { () -> DerivedMapping<HrrrSurfaceVariable>? in
                builds.increment()
                return nil
            }
            #expect(mapping != nil)
        }
        #expect(builds.count == 0)
        // Corrected and uncorrected mappings read different inputs
        let small = VariableHourlyDeriver(reader: locations[0], options: options, domainRegistry: .ncep_gfs013, mappingCache: cache)
        let large = VariableHourlyDeriver(reader: locations[2], options: options, domainRegistry: .ncep_gfs013, mappingCache: cache)
        let variable = try #require(ForecastVariable(rawValue: "snowfall_water_equivalent"))
        guard case .direct = small.getDeriverMap(variable: variable) else {
            Issue.record("Expected stored snowfall water equivalent")
            return
        }
        guard case .two = large.getDeriverMap(variable: variable) else {
            Issue.record("Expected temperature corrected snowfall water equivalent")
            return
        }
    }

    @Test func pressureAndHeightKeys() throws {
        let surface = try #require(ForecastVariable(rawValue: "temperature_2m_previous_day1"))
        #expect(VariableHourlyMappingKey(surface) == .surface(.temperature_2m))
        let pressure = try #require(ForecastVariable(rawValue: "temperature_850hPa"))
        let spread = try #require(ForecastVariable(rawValue: "temperature_850hPa_spread"))
        #expect(VariableHourlyMappingKey(pressure) == .pressure(.temperature, level: 850, isSpread: false))
        #expect(VariableHourlyMappingKey(spread) == .pressure(.temperature, level: 850, isSpread: true))
        let height = try #require(ForecastVariable(rawValue: "wind_speed_1000m"))
        #expect(VariableHourlyMappingKey(height) == .height(.wind_speed, level: 1000))
    }

    @Test func tableBuildsOncePerKey() {
        let table = DerivedMappingTable<Int>(maximumMappings: 8)
        let builds = BuildCounter()
        for _ in 0..<3 {
            for key in [1, 2] {
                _ = table.mapping(for: key) { () -> DerivedMapping<HrrrSurfaceVariable>? in
                    builds.increment()
                    return key == 1 ? .direct(.temperature_2m) : nil
                }
            }
        }
        #expect(builds.count == 2)
        guard case .direct(let variable) = table.mapping(for: 1, build: { () -> DerivedMapping<HrrrSurfaceVariable>? in nil }) else {
            Issue.record("Expected stored mapping")
            return
        }
        #expect(variable == .temperature_2m)
        #expect(table.mapping(for: 2, build: { () -> DerivedMapping<HrrrSurfaceVariable>? in .direct(.pressure_msl) }) == nil)
    }
    /// Requests with another panel orientation must not use mappings of the default orientation, and the reverse.
    @Test func panelOrientationIsNotShared() async throws {
        let cache = VariableHourlyMappingCache()
        let variable = try #require(ForecastVariable(rawValue: "global_tilted_irradiance"))
        var results = [DataAndUnit?]()
        for (tilt, azimuth) in [(Float(0), Float(0)), (30, 20), (0, 0), (30, -45)] {
            let options = try GenericReaderOptions(tilt: tilt, azimuth: azimuth)
            let shared = VariableHourlyDeriver(reader: locations[0], options: options, domainRegistry: .ncep_gfs013, mappingCache: cache)
            let alone = VariableHourlyDeriver(reader: locations[0], options: options, domainRegistry: .ncep_gfs013, mappingCache: nil)
            let result = try await shared.get(variable: variable, time: time)
            #expect(sameValues(result, try await alone.get(variable: variable, time: time)), "tilt \(tilt) azimuth \(azimuth)")
            results.append(result)
        }
        #expect(!sameValues(results[0], results[1]))
        #expect(sameValues(results[0], results[2]))
        #expect(!sameValues(results[1], results[3]))
    }

    @Test func tableStoresAtMostMaximumMappings() {
        let table = DerivedMappingTable<Int>(maximumMappings: 1)
        let builds = BuildCounter()
        for _ in 0..<3 {
            for key in [1, 2] {
                _ = table.mapping(for: key) { () -> DerivedMapping<HrrrSurfaceVariable>? in
                    builds.increment()
                    return .direct(.temperature_2m)
                }
            }
        }
        // Key 1 is stored, key 2 is built every time
        #expect(builds.count == 4)
    }
}

private final class BuildCounter: @unchecked Sendable {
    private(set) var count = 0
    func increment() {
        count += 1
    }
}
