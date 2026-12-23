import Foundation
import OmFileIO
import OmTime

/// Local and S3 files share the Open-Meteo hierarchy. Available files vary by model and upload settings.
///
/// ```text
/// data/<model>/
/// ├── static/
/// │   ├── meta.json
/// │   ├── HSURF.om, soil_type.om
/// │   ├── coordinates.om, nn_weights.om, grid.bin
/// │   ├── lat_<latitude>.om               copernicus_dem90, integers from -90 to 90
/// │   └── <name>.om                       other model-specific fields
/// └── <variable>[_previous_day<N>][_member<NN>]/
///     ├── chunk_<index>.om
///     ├── year_<year>.om
///     ├── master_0.om
///     ├── rolling.om
///     └── linear_bias_seasonal.om
///
/// data_run/<model>/
/// ├── latest.json
/// └── YYYY/MM/DD/HHmmZ/
///     ├── meta.json
///     └── <variable>.om                   one variable across the forecast horizon
///
/// data_spatial/<model>/
/// ├── latest<suffix>.json
/// ├── in-progress<suffix>.json
/// └── YYYY/MM/DD/HHmmZ/
///     ├── meta<suffix>.json
///     └── <validTime><suffix>.om          multiple variables at one valid time
/// ```
///
/// In `data/`, brackets mark optional directory suffixes. Zero values are omitted.
/// For example, `temperature_2m_previous_day1_member05/` selects day 1 and member 5.
///
/// The dated directories identify the UTC run, e.g. `2026/08/30/1200Z/`. Spatial filenames
/// use `YYYY-MM-DDTHHmm` for the valid time. The suffix is empty or `_<realm>` for both
/// OM and JSON files. For example, `2026-08-30T1300.om` and `2026-08-30T1300_model-levels.om`
/// share the same run directory alongside `meta.json` and `meta_model-levels.json`.
///
/// TODO:
/// - Variables should be mapped to an enum with a combination of `ForecastSurfaceVariable`, `ForecastVariableWeekly` and `ForecastVariableMonthly`. However, first the API middleware needs to be rebuild and additional cases for files like `river_discharge_member05.om` added (or glofas needs to be rewritten).
final class OpenMeteoFileTree: OmDirectory {
    var state: OmDirectoryState
    init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

    let data = KeyedDirectory<DomainRegistry, DataTree>(prefix: "data/")
    let dataRun = KeyedDirectory<DomainRegistry, RunTree>(prefix: "data_run/")
    let dataSpatial = KeyedDirectory<DomainRegistry, SpatialTree>(prefix: "data_spatial/")

    func child(_ name: String, create: Bool) -> (any OmDirectory)? {
        switch name {
        case "data": return data
        case "data_run": return dataRun
        case "data_spatial": return dataSpatial
        default: return nil
        }
    }

    func eachChild(_ visit: (any OmDirectory) -> Void) {
        if data.state.present { visit(data) }
        if dataRun.state.present { visit(dataRun) }
        if dataSpatial.state.present { visit(dataSpatial) }
    }
}

extension OpenMeteoFileTree {
    /// Parse a child name into its lookup key. Run times also need the date
    /// from the parent prefix. Return nil for names outside this layout.
    protocol DirectoryKey {
        associatedtype Value: Hashable
        static func directoryKey(_ name: String, in prefix: String) -> Value?
    }

    protocol Branch: OmDirectory {
        associatedtype Key: DirectoryKey
        associatedtype Child: OmDirectory
        var children: [Key.Value: Child] { get set }
    }

    final class KeyedDirectory<Key: DirectoryKey, Child: OmDirectory>: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        var children = [Key.Value: Child]()
    }

    final class DataTree: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        typealias Key = String
        var children = [String: VariableDirectory]()
        private(set) var staticFiles: StaticFiles?

        func child(_ name: String, create: Bool) -> (any OmDirectory)? {
            guard name == "static" else { return keyedChild(name, create: create) }
            if create && staticFiles == nil { staticFiles = StaticFiles(prefix: state.prefix + "static/") }
            return staticFiles
        }

        func eachChild(_ visit: (any OmDirectory) -> Void) {
            if let staticFiles { visit(staticFiles) }
            eachKeyedChild(visit)
        }

        func prune() {
            if staticFiles?.state.present == false { staticFiles = nil }
            pruneKeyedChildren()
        }
    }

    /// Named OM files for additional static fields and run variables.
    protocol NamedOmFiles: OmDirectory {
        associatedtype Payload
        var variables: [String: OmFileEntry<Payload>] { get set }
    }

    // Coordinates store latitude and longitude in separate child arrays.
    enum CoordinatesPayload {}

    final class StaticFiles: NamedOmFiles {
        var state: OmDirectoryState
        private let isDem90: Bool

        init(prefix: String) {
            state = OmDirectoryState(prefix: prefix)
            isDem90 = prefix == "data/copernicus_dem90/static/"
        }

        var variables = [String: OmFileEntry<OmFileLocalRemoteOmReader>]()
        private(set) var elevation: OmFileEntry<OmFileLocalRemoteOmReader>?
        private(set) var soilType: OmFileEntry<OmFileLocalRemoteOmReader>?
        private(set) var coordinates: OmFileEntry<CoordinatesPayload>?
        private(set) var weights: OmFileEntry<[Int]>?
        private(set) var latitudeLines = [Int: OmFileEntry<OmFileLocalRemoteOmReader>]()
        var meta: OmFileEntry<ModelUpdateMetaJson>?
        var grid: OmFileEntry<IconNativeGridPayload>?

        /// Storage can include lat_90.om even though the DEM writer stops at 89.
        /// Only canonical names map to an integer so distinct S3 keys cannot alias.
        private static func latitude(_ name: String) -> Int? {
            guard name.hasSuffix(".om") else { return nil }
            let digits = name.dropFirst(4).dropLast(3)
            guard let latitude = Int(digits), (-90...90).contains(latitude),
                  digits == String(latitude) else { return nil }
            return latitude
        }

        enum FileKey {
            case meta, grid, latitude(Int), field(StaticOmFile), named(String)
        }

        func fileKey(_ name: String) -> FileKey? {
            if name == "meta.json" { return .meta }
            if name == "grid.bin" { return .grid }
            if isDem90 && name.hasPrefix("lat_") { return Self.latitude(name).map(FileKey.latitude) }
            if let field = StaticOmFile(rawValue: name) { return .field(field) }
            return Self.variableName(name).map(FileKey.named)
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            switch key {
            case .meta: return meta?.typed()
            case .grid: return grid?.typed()
            case .latitude(let latitude): return latitudeLines[latitude]?.typed()
            case .field(.elevation): return elevation?.typed()
            case .field(.soilType): return soilType?.typed()
            case .field(.coordinates): return coordinates?.typed()
            case .field(.weights): return weights?.typed()
            case .named(let name): return variables[name]?.typed()
            }
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            switch key {
            case .meta: meta = file?.typed()
            case .grid: grid = file?.typed()
            case .latitude(let latitude): latitudeLines[latitude] = file?.typed()
            case .field(.elevation): elevation = file?.typed()
            case .field(.soilType): soilType = file?.typed()
            case .field(.coordinates): coordinates = file?.typed()
            case .field(.weights): weights = file?.typed()
            case .named(let name): variables[name] = file?.typed()
            }
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            if let meta { visit(meta.typed()) }
            if let grid { visit(grid.typed()) }
            if let elevation { visit(elevation.typed()) }
            if let soilType { visit(soilType.typed()) }
            if let coordinates { visit(coordinates.typed()) }
            if let weights { visit(weights.typed()) }
            for line in latitudeLines.values { visit(line.typed()) }
            eachNamedFile(visit)
        }
    }

    enum YearKey: DirectoryKey {
        static func directoryKey(_ name: String, in prefix: String) -> Int? {
            guard name.utf8.count == 4, let year = Int(name), year >= 1000 else { return nil }
            return year
        }
    }

    enum MonthKey: DirectoryKey {
        static func directoryKey(_ name: String, in prefix: String) -> UInt8? {
            guard name.utf8.count == 2, !name.hasPrefix("+"),
                  let month = UInt8(name), (1...12).contains(month) else { return nil }
            return month
        }
    }

    enum DayKey: DirectoryKey {
        static func directoryKey(_ name: String, in prefix: String) -> UInt8? {
            guard name.utf8.count == 2, !name.hasPrefix("+"),
                  let day = UInt8(name), (1...31).contains(day) else { return nil }
            return day
        }
    }

    enum RunKey: DirectoryKey {
        static func directoryKey(_ name: String, in prefix: String) -> Timestamp? {
            guard name.utf8.count == 5, name.last == "Z", name.utf8.dropLast().allSatisfy({ (48...57).contains($0) }),
                  let hhmm = Int(name.dropLast()), hhmm / 100 < 24, hhmm % 100 < 60 else { return nil }
            let date = prefix.suffix(11)
            guard let year = Int(date.prefix(4)), let month = Int(date.dropFirst(5).prefix(2)),
                  let day = Int(date.dropFirst(8).prefix(2)), day <= Timestamp.daysInMonth(year: year, month: month) else { return nil }
            return Timestamp(year, month, day, hhmm / 100, hhmm % 100)
        }
    }

    typealias Day<Files: OmDirectory> = KeyedDirectory<RunKey, Files>
    typealias Month<Files: OmDirectory> = KeyedDirectory<DayKey, Day<Files>>
    typealias Year<Files: OmDirectory> = KeyedDirectory<MonthKey, Month<Files>>

    final class RunTree: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<RunFiles>]()
        var latest: OmFileEntry<FullRunMetaJson>?

        enum FileKey { case latest }

        func fileKey(_ name: String) -> FileKey? {
            name == "latest.json" ? .latest : nil
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            latest?.typed()
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            latest = file?.typed()
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            if let latest { visit(latest.typed()) }
        }
    }

    final class RunFiles: NamedOmFiles {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        var variables = [String: OmFileEntry<OmFileLocalRemoteOmReader>]()
        var meta: OmFileEntry<FullRunMetaJson>?

        enum FileKey { case meta, variable(String) }

        func fileKey(_ name: String) -> FileKey? {
            if name == "meta.json" { return .meta }
            return Self.variableName(name).map(FileKey.variable)
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            switch key {
            case .meta: return meta?.typed()
            case .variable(let name): return variables[name]?.typed()
            }
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            switch key {
            case .meta: meta = file?.typed()
            case .variable(let name): variables[name] = file?.typed()
            }
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            if let meta { visit(meta.typed()) }
            eachNamedFile(visit)
        }
    }

    private static func matchesMetadataStem(_ name: String, stem: String) -> Bool {
        guard name.hasPrefix(stem) else { return false }
        let suffix = name.dropFirst(stem.count).dropLast(5)
        return suffix.isEmpty || (suffix.first == "_" && suffix.count > 1)
    }

    final class SpatialTree: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<SpatialFiles>]()
        var metadata = [String: OmFileEntry<DataSpatialJson>]()

        typealias FileKey = String

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".json"),
                  OpenMeteoFileTree.matchesMetadataStem(name, stem: "latest") ||
                  OpenMeteoFileTree.matchesMetadataStem(name, stem: "in-progress") else { return nil }
            return name
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            metadata[key]?.typed()
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            metadata[key] = file?.typed()
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            for file in metadata.values { visit(file.typed()) }
        }
    }

    enum SpatialPayload {}
    final class SpatialFiles: OmDirectory {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        var metadata = [String: OmFileEntry<DataSpatialJson>]()
        var timesteps = [Timestep: OmFileEntry<SpatialPayload>]()

        enum FileKey { case meta(String), timestep(Timestep) }

        func fileKey(_ name: String) -> FileKey? {
            if let time = Timestep(name) { return .timestep(time) }
            guard name.hasSuffix(".json"), OpenMeteoFileTree.matchesMetadataStem(name, stem: "meta") else { return nil }
            return .meta(name)
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            switch key {
            case .meta(let name): return metadata[name]?.typed()
            case .timestep(let time): return timesteps[time]?.typed()
            }
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            switch key {
            case .meta(let name): metadata[name] = file?.typed()
            case .timestep(let time): timesteps[time] = file?.typed()
            }
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            for file in metadata.values { visit(file.typed()) }
            for file in timesteps.values { visit(file.typed()) }
        }
    }

    struct Timestep: Hashable {
        let validTime: Timestamp
        let suffix: String

        init?(_ name: String) {
            guard name.hasSuffix(".om"), let validTime = OpenMeteoFileTree.parseTime(name.prefix(15)) else { return nil }
            let suffix = name.dropLast(3).dropFirst(15)
            guard suffix.isEmpty || (suffix.first == "_" && suffix.count > 1) else { return nil }
            self.validTime = validTime
            self.suffix = String(suffix)
        }
    }

    /// YYYY-MM-DDTHHmm. Validate components before constructing Timestamp.
    private static func parseTime(_ text: Substring) -> Timestamp? {
        guard text.utf8.count == 15 else { return nil }
        var digits = 0
        for (index, byte) in text.utf8.prefix(15).enumerated() {
            switch index {
            case 4, 7: guard byte == 45 else { return nil }
            case 10: guard byte == 84 else { return nil }
            default:
                guard (48...57).contains(byte) else { return nil }
                digits = digits * 10 + Int(byte - 48)
            }
        }
        let year = digits / 100000000
        let month = digits / 1000000 % 100
        let day = digits / 10000 % 100
        let hour = digits / 100 % 100
        let minute = digits % 100
        guard year >= 1000, (1...12).contains(month), (1...Timestamp.daysInMonth(year: year, month: month)).contains(day),
              hour < 24, minute < 60 else { return nil }
        return Timestamp(year, month, day, hour, minute)
    }

    /// Read snapshots share the directory's dictionaries until a listing changes.
    struct VariableFiles<Payload: OmFilePayload>: Sendable {
        private(set) var chunks = [Int: OmFileEntry<Payload>]()
        private(set) var years = [Int: OmFileEntry<Payload>]()
        var master: OmFileEntry<Payload>?
        var rolling: OmFileEntry<Payload>?
        var seasonalBias: OmFileEntry<Payload>?
        private(set) var chunkRange = 0..<0
        private(set) var yearRange = 0..<0

        func chunk(_ index: Int) -> OmFileEntry<Payload>? {
            chunkRange.contains(index) ? chunks[index] : nil
        }

        func year(_ year: Int) -> OmFileEntry<Payload>? { years[year] }

        fileprivate mutating func setChunk(_ file: OmFileEntry<Payload>?, at index: Int) {
            let last = chunkRange.upperBound - 1
            let hasLocalCutoff = !chunkRange.isEmpty && chunks[last]?.local != nil
            chunks[index] = file
            if chunks.isEmpty {
                chunkRange = 0..<0
                return
            }
            if chunkRange.isEmpty {
                chunkRange = index..<(index + 1)
                return
            }

            var lower = chunkRange.lowerBound
            var upper = chunkRange.upperBound
            if index == last && (file == nil || (hasLocalCutoff && file?.local == nil)) {
                // Losing the cutoff can reveal newer remote chunks beyond the old range.
                var first = Int.max
                var latest = Int.min
                var latestLocal: Int?
                for (i, entry) in chunks {
                    first = min(first, i)
                    latest = max(latest, i)
                    if entry.local != nil { latestLocal = max(latestLocal ?? i, i) }
                }
                lower = first
                upper = (latestLocal ?? latest) + 1
            } else if let file {
                lower = min(lower, index)
                // Remote history can fill gaps, but cannot extend a local forecast.
                if file.local != nil && !hasLocalCutoff {
                    upper = index + 1
                } else if file.local != nil || !hasLocalCutoff {
                    upper = max(upper, index + 1)
                }
            } else if index == lower, let first = chunks.keys.min() {
                lower = first
            }
            chunkRange = lower..<upper
        }

        fileprivate mutating func setYear(_ file: OmFileEntry<Payload>?, at year: Int) {
            years[year] = file
            if file != nil {
                yearRange = yearRange.isEmpty
                    ? year..<(year + 1)
                    : min(yearRange.lowerBound, year)..<max(yearRange.upperBound, year + 1)
            } else if years.isEmpty {
                yearRange = 0..<0
            } else if year == yearRange.lowerBound, let first = years.keys.min() {
                yearRange = first..<yearRange.upperBound
            } else if year == yearRange.upperBound - 1, let last = years.keys.max() {
                yearRange = yearRange.lowerBound..<(last + 1)
            }
        }
    }

    typealias VariableDirectory = Series<OmFileLocalRemoteOmReader>

    final class Series<Payload: OmFilePayload>: OmDirectory {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        private(set) var files = VariableFiles<Payload>()

        enum FileKey {
            case master, rolling, seasonalBias
            case chunk(Int), year(Int)
        }

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".om") else { return nil }
            // Int.max has no representable exclusive upper bound.
            if name.hasPrefix("chunk_") {
                guard let index = Int(name.dropFirst("chunk_".count).dropLast(3)), index < Int.max else { return nil }
                return .chunk(index)
            }
            if name.hasPrefix("year_") {
                guard let year = Int(name.dropFirst("year_".count).dropLast(3)), year < Int.max else { return nil }
                return .year(year)
            }
            switch name {
            case "master_0.om": return .master
            case "rolling.om": return .rolling
            case "linear_bias_seasonal.om": return .seasonalBias
            default: return nil
            }
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            switch key {
            case .master: return files.master?.typed()
            case .rolling: return files.rolling?.typed()
            case .seasonalBias: return files.seasonalBias?.typed()
            case .chunk(let n): return files.chunks[n]?.typed()
            case .year(let n): return files.years[n]?.typed()
            }
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            switch key {
            case .master: files.master = file?.typed()
            case .rolling: files.rolling = file?.typed()
            case .seasonalBias: files.seasonalBias = file?.typed()
            case .chunk(let n): files.setChunk(file?.typed(), at: n)
            case .year(let n): files.setYear(file?.typed(), at: n)
            }
        }

        func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {
            if let master = files.master { visit(master.typed()) }
            if let rolling = files.rolling { visit(rolling.typed()) }
            for file in files.chunks.values { visit(file.typed()) }
            for file in files.years.values { visit(file.typed()) }
            if let bias = files.seasonalBias { visit(bias.typed()) }
        }
    }
}

extension DomainRegistry: OpenMeteoFileTree.DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> DomainRegistry? {
        DomainRegistry(rawValue: name)
    }
}

extension String: OpenMeteoFileTree.DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> String? { name }
}

extension OpenMeteoFileTree.Branch {
    func child(_ name: String, create: Bool) -> (any OmDirectory)? {
        keyedChild(name, create: create)
    }

    func keyedChild(_ name: String, create: Bool) -> (any OmDirectory)? {
        guard let key = Key.directoryKey(name, in: state.prefix) else { return nil }
        if let child = children[key] { return child }
        guard create else { return nil }
        let child = Child(prefix: state.prefix + name + "/")
        children[key] = child
        return child
    }

    func eachChild(_ visit: (any OmDirectory) -> Void) {
        eachKeyedChild(visit)
    }

    func eachKeyedChild(_ visit: (any OmDirectory) -> Void) {
        for child in children.values { visit(child) }
    }

    func prune() { pruneKeyedChildren() }

    func pruneKeyedChildren() {
        children = children.filter { $0.value.state.present }
    }
}

extension OpenMeteoFileTree.NamedOmFiles {
    static func variableName(_ name: String) -> String? {
        guard name.utf8.count > 3, name.hasSuffix(".om") else { return nil }
        return String(name.dropLast(3))
    }

    func eachNamedFile(_ visit: (OmFileEntry<Void>) -> Void) {
        for file in variables.values { visit(file.typed()) }
    }
}
