import Foundation
import Testing
@testable import App

/// `GenericReaderMultiSameType` skips readers of domains without time series for variables that `requiresStoredData`.
/// That only keeps the output identical if such readers return nil or only missing values, and if every reader of a
/// model returns the same unit. Check both for every model and forecast variable with readers of domains without data.
@Suite struct DerivedVariablesWithoutDataTests {
    private enum Outcome: Equatable {
        case none
        case missing(SiUnit)
        case values(SiUnit)

        var unit: SiUnit? {
            switch self {
            case .none: return nil
            case .missing(let unit), .values(let unit): return unit
            }
        }
    }

    private static var variables: [ForecastVariable] {
        // Previous days use the same derivations with other files
        var variables = ForecastSurfaceVariable.allCases.map { ForecastVariable.surface(.init($0, 0)) }
        for level in [1000, 975, 850, 500, 50] {
            for variable in ForecastPressureVariableType.allCases {
                for isSpread in level == 850 ? [false, true] : [false] {
                    variables.append(.pressure(.init(variable: .init(variable: variable, level: level), isSpread: isSpread)))
                }
            }
        }
        for level in [10, 80, 100, 120, 180] {
            for variable in ForecastHeightVariableType.allCases {
                variables.append(.height(.init(variable: variable, level: level)))
            }
        }
        return variables
    }

    /// Hourly and 15-minutely steps, both with day and night almost everywhere
    private static let times = [
        TimerangeDt(start: Timestamp(2026, 6, 20), nTime: 48, dtSeconds: 3600).toSettings(),
        TimerangeDt(start: Timestamp(2026, 12, 20), nTime: 96, dtSeconds: 900).toSettings()
    ]

    /// Places inside the regional models, besides the centre of each model grid
    private static let places: [(lat: Float, lon: Float)] = [
        (47.0, 8.0), (52.1, 5.2), (41.9, 1.9), (40.0, -100.0), (35.7, 139.7), (-33.9, 151.2), (-23.5, -46.6), (64.1, -21.9)
    ]

    /// Readers combined by a `GenericReaderMultiSameType`, also nested ones, highest priority first
    private static func chains(_ reader: (any GenericReaderOptionalProtocol<ForecastVariable>)?) -> [[any GenericReaderOptionalProtocol<ForecastVariable>]] {
        guard let multi = reader as? GenericReaderMultiSameType<ForecastVariable> else {
            return []
        }
        return [multi.reader.reversed()] + multi.reader.flatMap { chains($0) }
    }

    private static func gridCentre(of model: MultiDomains) async -> (lat: Float, lon: Float)? {
        guard let mapping = try? await model.getDomainAndVariable() else {
            return nil
        }
        let domain: (any GenericDomain)?
        if let grid = mapping.gridForBoundingBoxRequests {
            domain = grid
        } else if case .domain(let last, _)? = mapping.primary.last {
            domain = last
        } else {
            domain = nil
        }
        guard let grid = domain?.grid else {
            return nil
        }
        let centre = grid.getCoordinates(gridpoint: grid.ny / 2 * grid.nx + grid.nx / 2)
        return (centre.latitude, centre.longitude)
    }

    @Test func readersOfDomainsWithoutDataOnlyReturnMissingValues() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.dataDirectory, withIntermediateDirectories: true)
        let options = try GenericReaderOptions()
        let variables = Self.variables
        var valuesWithoutData = [String: Set<String>]()
        var mixedUnits = [String: Set<String>]()
        var checkedReaders = 0

        for model in MultiDomains.allCases {
            let centre = await Self.gridCentre(of: model)
            for place in (centre.map { [$0] } ?? []) + Self.places {
                let readers: MultiDomains.ForecastReaderResult?
                do {
                    readers = try await model.getReaders(lat: place.lat, lon: place.lon, elevation: .nan, mode: .nearest, options: options, biasCorrection: false, include15Min: true)
                } catch {
                    continue
                }
                for chain in Self.chains(readers?.hourly) where chain.contains(where: { !$0.hasStoredData }) {
                    checkedReaders += chain.filter { !$0.hasStoredData }.count
                    for time in Self.times {
                        // Steps that are neither a fraction nor a multiple of the model step cannot be aggregated (10-minute satellite domains)
                        if chain.contains(where: { time.dtSeconds > $0.modelDtSeconds && time.dtSeconds % $0.modelDtSeconds != 0 }) {
                            continue
                        }
                        for variable in variables {
                            var units = Set<String>()
                            for reader in chain {
                                let outcome: Outcome
                                do {
                                    if let data = try await reader.get(variable: variable, time: time) {
                                        outcome = data.data.contains(where: { !$0.isNaN }) ? .values(data.unit) : .missing(data.unit)
                                    } else {
                                        outcome = .none
                                    }
                                } catch {
                                    continue
                                }
                                if let unit = outcome.unit {
                                    units.insert("\(unit)")
                                }
                                if !reader.hasStoredData, case .values = outcome, variable.requiresStoredData {
                                    valuesWithoutData[variable.rawValue, default: []].insert(model.rawValue)
                                }
                            }
                            if units.count > 1, variable.requiresStoredData {
                                mixedUnits[variable.rawValue, default: []].insert("\(model.rawValue): \(units.sorted())")
                            }
                        }
                    }
                }
                // The centre of the grid is enough if it is covered
                if centre != nil && readers?.hourly != nil {
                    break
                }
            }
        }
        #expect(checkedReaders > 100, "Too few readers of domains without data were built: \(checkedReaders)")
        for (variable, models) in valuesWithoutData.sorted(by: { $0.key < $1.key }) {
            Issue.record("\(variable) has values without stored data in \(models.sorted())")
        }
        for (variable, models) in mixedUnits.sorted(by: { $0.key < $1.key }) {
            Issue.record("\(variable) has different units: \(models.sorted())")
        }
    }

    @Test func pressureAndHeightVariablesRequireData() {
        #expect(ForecastVariable(rawValue: "temperature_850hPa")?.requiresStoredData == true)
        #expect(ForecastVariable(rawValue: "temperature_850hPa_spread")?.requiresStoredData == true)
        #expect(ForecastVariable(rawValue: "wind_speed_80m")?.requiresStoredData == true)
        #expect(ForecastVariable(rawValue: "temperature_2m_previous_day1")?.requiresStoredData == true)
        #expect(ForecastVariable(rawValue: "is_day")?.requiresStoredData == false)
        #expect(ForecastVariable(rawValue: "is_day_previous_day1")?.requiresStoredData == false)
        #expect(ForecastVariableDaily.temperature_2m_max.requiresStoredData == false)
    }
}

@Suite struct GenericReaderMultiSameTypeStoredDataTests {
    /// Returns fixed data, or nil
    private struct FixedReader: GenericReaderOptionalProtocol {
        typealias VariableOpt = ForecastVariable

        let data: [Float]?
        let unit: SiUnit
        let hasStoredData: Bool
        var onReleaseCache: (() -> Void)? = nil
        let modelLat: Float = 47
        let modelLon: Float = 8
        let modelElevation = ElevationOrSea.elevation(500)
        let targetElevation: Float = 500
        let modelDtSeconds = 3600

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }

        func get(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
            data.map { DataAndUnit($0, unit) }
        }

        func prefetchData(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> Bool { false }

        func releaseCache() {
            onReleaseCache?()
        }
    }

    private let time = TimerangeDt(start: Timestamp(2026, 12, 16), nTime: 4, dtSeconds: 3600).toSettings()
    private let nan = Float.nan

    /// Same readers, but all claim to store data, so nothing is skipped
    private func withoutShortcut(_ readers: [FixedReader], smoothTransitions: Bool) -> GenericReaderMultiSameType<ForecastVariable> {
        GenericReaderMultiSameType(reader: readers.map { FixedReader(data: $0.data, unit: $0.unit, hasStoredData: true) }, smoothTransitions: smoothTransitions)
    }

    private func same(_ a: DataAndUnit?, _ b: DataAndUnit?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.unit == b.unit && a.data.count == b.data.count && zip(a.data, b.data).allSatisfy { $0 == $1 || ($0.isNaN && $1.isNaN) }
    }

    @Test(arguments: [true, false])
    func skippingDomainsWithoutDataKeepsTheResult(smoothTransitions: Bool) async throws {
        let temperature = try #require(ForecastVariable(rawValue: "temperature_2m"))
        // Readers of one model return the same unit, see `readersOfDomainsWithoutDataOnlyReturnMissingValues`
        let cases: [[FixedReader]] = [
            // Lowest priority first, as in the mappings
            [.init(data: [1, 2, 3, 4], unit: .celsius, hasStoredData: true), .init(data: [nan, nan, nan, nan], unit: .celsius, hasStoredData: false)],
            [.init(data: [1, 2, 3, 4], unit: .celsius, hasStoredData: true), .init(data: nil, unit: .celsius, hasStoredData: false), .init(data: [9, nan, nan, 9], unit: .celsius, hasStoredData: true), .init(data: [nan, nan, nan, nan], unit: .celsius, hasStoredData: false)],
            [.init(data: [nan, nan, nan, nan], unit: .celsius, hasStoredData: false), .init(data: [nan, 5, nan, nan], unit: .celsius, hasStoredData: true)],
            // Only missing values from readers with data
            [.init(data: [nan, nan, nan, nan], unit: .celsius, hasStoredData: true), .init(data: [nan, nan, nan, nan], unit: .celsius, hasStoredData: false)],
            // Time ranges without steps
            [.init(data: [], unit: .celsius, hasStoredData: true), .init(data: [], unit: .celsius, hasStoredData: false)],
            // Readers with data return nothing: the unit of the reader without data is kept
            [.init(data: nil, unit: .celsius, hasStoredData: true), .init(data: [nan, nan, nan, nan], unit: .fahrenheit, hasStoredData: false)],
            [.init(data: [nan, nan, nan, nan], unit: .fahrenheit, hasStoredData: false)],
        ]
        for readers in cases {
            let multi = GenericReaderMultiSameType<ForecastVariable>(reader: readers.map { $0 as any GenericReaderOptionalProtocol<ForecastVariable> }, smoothTransitions: smoothTransitions)
            let reference = withoutShortcut(readers, smoothTransitions: smoothTransitions)
            let expected = try await reference.get(variable: temperature, time: time)
            let actual = try await multi.get(variable: temperature, time: time)
            #expect(same(actual, expected), "\(readers.map { ($0.data, $0.hasStoredData) })")
        }
    }

    @Test func variablesWithoutDataAreReadFromEveryDomain() async throws {
        // `is_day` has values without stored data. The highest priority reader must still provide it.
        let isDay = try #require(ForecastVariable(rawValue: "is_day"))
        let multi = GenericReaderMultiSameType<ForecastVariable>(reader: [
            FixedReader(data: [0, 0, 1, 1], unit: .dimensionless, hasStoredData: true),
            FixedReader(data: [0, 1, 1, 1], unit: .dimensionless, hasStoredData: false)
        ])
        #expect(try await multi.get(variable: isDay, time: time)?.data == [0, 1, 1, 1])
    }

    @Test func readerWithoutStoredDataForwardsReleaseCache() {
        var released = 0
        let wrapped = ReaderWithoutStoredData(reader: FixedReader(
            data: nil,
            unit: .dimensionless,
            hasStoredData: true,
            onReleaseCache: { released += 1 }
        ))
        #expect(wrapped.hasStoredData == false)
        wrapped.releaseCache()
        #expect(released == 1)
    }
}
