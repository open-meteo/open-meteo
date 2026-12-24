import Foundation
import Logging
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

    func eachFile(_ visit: (Never, OmFileEntry<Void>) -> Void) {}
    func fileKey(_ name: String) -> Never? { nil }
    func getFile(for key: Never) -> OmFileEntry<Void>? {}
    func setFile(_ file: OmFileEntry<Void>?, for key: Never) {}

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

    func listObjectsXML(localOnly: Bool, logger: Logger) -> String {
        var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, localOnly: localOnly, logger: logger)
        listing.appendDirectory(data.state)
        listing.appendDirectory(dataRun.state)
        listing.appendDirectory(dataSpatial.state)
        return listing.finish()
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

        func eachFile(_ visit: (Never, OmFileEntry<Void>) -> Void) {}
        func fileKey(_ name: String) -> Never? { nil }
        func getFile(for key: Never) -> OmFileEntry<Void>? {}
        func setFile(_ file: OmFileEntry<Void>?, for key: Never) {}

        var children = [Key.Value: Child]()
    }

    final class DataTree: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        func eachFile(_ visit: (Never, OmFileEntry<Void>) -> Void) {}
        func fileKey(_ name: String) -> Never? { nil }
        func getFile(for key: Never) -> OmFileEntry<Void>? {}
        func setFile(_ file: OmFileEntry<Void>?, for key: Never) {}

        typealias Key = String
        var children = [String: VariableDirectory]()
        private(set) var staticFiles: StaticFiles?

        func child(_ name: String, create: Bool) -> (any OmDirectory)? {
            guard name == "static" else { return keyedChild(name, create: create) }
            if create && staticFiles == nil { staticFiles = StaticFiles(prefix: state.prefix + "static/") }
            return staticFiles
        }

        func listObjectsXML(localOnly: Bool, logger: Logger) -> String {
            var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, localOnly: localOnly, logger: logger)
            if let staticFiles { listing.appendDirectory(staticFiles.state) }
            appendKeyedChildren(to: &listing)
            return listing.finish()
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

    // Coordinates store latitude and longitude in separate child arrays.
    enum CoordinatesPayload {}

    final class StaticFiles: OmDirectory {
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

        enum FileKey: Hashable {
            case meta, grid, latitude(Int), field(StaticOmFile), named(String)
        }

        func fileKey(_ name: String) -> FileKey? {
            if name == "meta.json" { return .meta }
            if name == "grid.bin" { return .grid }
            guard name.utf8.count > 3, name.hasSuffix(".om") else { return nil }
            if isDem90 && name.hasPrefix("lat_") {
                // Storage can include lat_90.om even though the DEM writer stops at 89.
                let digits = name.dropFirst(4).dropLast(3)
                guard let latitude = Int(digits), (-90...90).contains(latitude),
                      digits == String(latitude) else { return nil }
                return .latitude(latitude)
            }
            if let field = StaticOmFile(rawValue: name) { return .field(field) }
            return .named(String(name.dropLast(3)))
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

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            var count = 0
            if !localOnly || state.hasLocal {
                count = variables.count + latitudeLines.count
                if meta != nil { count += 1 }
                if grid != nil { count += 1 }
                if elevation != nil { count += 1 }
                if soilType != nil { count += 1 }
                if coordinates != nil { count += 1 }
                if weights != nil { count += 1 }
            }
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            if let meta { await listing.appendFile(meta, in: self) }
            if let grid { await listing.appendFile(grid, in: self) }
            if let elevation { await listing.appendFile(elevation, in: self) }
            if let soilType { await listing.appendFile(soilType, in: self) }
            if let coordinates { await listing.appendFile(coordinates, in: self) }
            if let weights { await listing.appendFile(weights, in: self) }
            for line in latitudeLines.values { await listing.appendFile(line, in: self) }
            for file in variables.values { await listing.appendFile(file, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            if let meta { visit(.meta, meta.typed()) }
            if let grid { visit(.grid, grid.typed()) }
            if let elevation { visit(.field(.elevation), elevation.typed()) }
            if let soilType { visit(.field(.soilType), soilType.typed()) }
            if let coordinates { visit(.field(.coordinates), coordinates.typed()) }
            if let weights { visit(.field(.weights), weights.typed()) }
            for (latitude, line) in latitudeLines { visit(.latitude(latitude), line.typed()) }
            for (name, file) in variables { visit(.named(name), file.typed()) }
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

        enum FileKey: Hashable { case latest }

        func fileKey(_ name: String) -> FileKey? {
            name == "latest.json" ? .latest : nil
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            latest?.typed()
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            latest = file?.typed()
        }

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            let count = latest == nil || (localOnly && !state.hasLocal) ? 0 : 1
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            appendKeyedChildren(to: &listing)
            if let latest { await listing.appendFile(latest, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            if let latest { visit(.latest, latest.typed()) }
        }
    }

    final class RunFiles: OmDirectory {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        var variables = [String: OmFileEntry<OmFileLocalRemoteOmReader>]()
        var meta: OmFileEntry<FullRunMetaJson>?

        enum FileKey: Hashable { case meta, variable(String) }

        func fileKey(_ name: String) -> FileKey? {
            if name == "meta.json" { return .meta }
            guard name.utf8.count > 3, name.hasSuffix(".om") else { return nil }
            return .variable(String(name.dropLast(3)))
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

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            let count = localOnly && !state.hasLocal ? 0 : variables.count + (meta == nil ? 0 : 1)
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            if let meta { await listing.appendFile(meta, in: self) }
            for file in variables.values { await listing.appendFile(file, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            if let meta { visit(.meta, meta.typed()) }
            for (name, file) in variables { visit(.variable(name), file.typed()) }
        }
    }

    final class SpatialTree: Branch {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<SpatialFiles>]()
        var metadata = [String: OmFileEntry<DataSpatialJson>]()

        typealias FileKey = String

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".json") else { return nil }
            let stem = name.dropLast(5)
            if stem == "latest" || stem == "in-progress" { return name }
            if stem.hasPrefix("latest_") && stem.count > "latest_".count { return name }
            if stem.hasPrefix("in-progress_") && stem.count > "in-progress_".count { return name }
            return nil
        }

        func getFile(for key: FileKey) -> OmFileEntry<Void>? {
            metadata[key]?.typed()
        }

        func setFile(_ file: OmFileEntry<Void>?, for key: FileKey) {
            metadata[key] = file?.typed()
        }

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            let count = localOnly && !state.hasLocal ? 0 : metadata.count
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            appendKeyedChildren(to: &listing)
            for file in metadata.values { await listing.appendFile(file, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            for (name, file) in metadata { visit(name, file.typed()) }
        }
    }

    enum SpatialPayload {}
    final class SpatialFiles: OmDirectory {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        var metadata = [String: OmFileEntry<DataSpatialJson>]()
        var timesteps = [Timestep: OmFileEntry<SpatialPayload>]()

        enum FileKey: Hashable { case meta(String), timestep(Timestep) }

        func fileKey(_ name: String) -> FileKey? {
            if let time = Timestep(name) { return .timestep(time) }
            guard name.hasSuffix(".json") else { return nil }
            let stem = name.dropLast(5)
            guard stem == "meta" || (stem.hasPrefix("meta_") && stem.count > "meta_".count) else { return nil }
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

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            let count = localOnly && !state.hasLocal ? 0 : metadata.count + timesteps.count
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            for file in metadata.values { await listing.appendFile(file, in: self) }
            for file in timesteps.values { await listing.appendFile(file, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            for (name, file) in metadata { visit(.meta(name), file.typed()) }
            for (time, file) in timesteps { visit(.timestep(time), file.typed()) }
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
        private(set) var lastLocalChunk: Int?

        func chunk(_ index: Int) -> OmFileEntry<Payload>? { chunks[index] }
        func year(_ year: Int) -> OmFileEntry<Payload>? { years[year] }

        fileprivate mutating func setChunk(_ file: OmFileEntry<Payload>?, at index: Int) {
            Self.update(file, at: index, in: &chunks, range: &chunkRange)
            if file?.local != nil {
                lastLocalChunk = max(lastLocalChunk ?? index, index)
            } else if index == lastLocalChunk {
                lastLocalChunk = chunks.lazy.compactMap { $0.value.local == nil ? nil : $0.key }.max()
            }
        }

        fileprivate mutating func setYear(_ file: OmFileEntry<Payload>?, at year: Int) {
            Self.update(file, at: year, in: &years, range: &yearRange)
        }

        private static func update(_ file: OmFileEntry<Payload>?, at index: Int,
                                   in entries: inout [Int: OmFileEntry<Payload>], range: inout Range<Int>) {
            entries[index] = file
            if file != nil {
                range = range.isEmpty ? index..<(index + 1) : min(range.lowerBound, index)..<max(range.upperBound, index + 1)
            } else if entries.isEmpty {
                range = 0..<0
            } else if index == range.lowerBound, let first = entries.keys.min() {
                range = first..<range.upperBound
            } else if index == range.upperBound - 1, let last = entries.keys.max() {
                range = range.lowerBound..<(last + 1)
            }
        }
    }

    typealias VariableDirectory = Series<OmFileLocalRemoteOmReader>

    final class Series<Payload: OmFilePayload>: OmDirectory {
        var state: OmDirectoryState
        init(prefix: String) { state = OmDirectoryState(prefix: prefix) }

        private(set) var files = VariableFiles<Payload>()

        enum FileKey: Hashable {
            case master, rolling, seasonalBias
            case chunk(Int), year(Int)
        }

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".om") else { return nil }
            if name.hasPrefix("chunk_") {
                return Self.parseIndex(name.dropFirst("chunk_".count).dropLast(3)).map(FileKey.chunk)
            }
            if name.hasPrefix("year_") {
                return Self.parseIndex(name.dropFirst("year_".count).dropLast(3)).map(FileKey.year)
            }
            switch name {
            case "master_0.om": return .master
            case "rolling.om": return .rolling
            case "linear_bias_seasonal.om": return .seasonalBias
            default: return nil
            }
        }

        /// Each index must identify exactly one object. Int.max cannot have an exclusive upper bound.
        static func parseIndex(_ digits: Substring) -> Int? {
            if digits.hasPrefix("0") { return digits == "0" ? 0 : nil }
            guard !digits.hasPrefix("+"), !digits.hasPrefix("-0"),
                  let index = Int(digits), index < Int.max else { return nil }
            return index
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

        nonisolated(nonsending) func listObjectsXML(localOnly: Bool, logger: Logger) async -> String {
            var count = 0
            if !localOnly || state.hasLocal {
                count = files.chunks.count + files.years.count
                if files.master != nil { count += 1 }
                if files.rolling != nil { count += 1 }
                if files.seasonalBias != nil { count += 1 }
            }
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, localOnly: localOnly, logger: logger)
            if let master = files.master { await listing.appendFile(master, in: self) }
            if let rolling = files.rolling { await listing.appendFile(rolling, in: self) }
            for file in files.chunks.values { await listing.appendFile(file, in: self) }
            for file in files.years.values { await listing.appendFile(file, in: self) }
            if let bias = files.seasonalBias { await listing.appendFile(bias, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void) {
            if let master = files.master { visit(.master, master.typed()) }
            if let rolling = files.rolling { visit(.rolling, rolling.typed()) }
            for (index, file) in files.chunks { visit(.chunk(index), file.typed()) }
            for (year, file) in files.years { visit(.year(year), file.typed()) }
            if let bias = files.seasonalBias { visit(.seasonalBias, bias.typed()) }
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

    func listObjectsXML(localOnly: Bool, logger: Logger) -> String {
        var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, localOnly: localOnly, logger: logger)
        appendKeyedChildren(to: &listing)
        return listing.finish()
    }

    func appendKeyedChildren(to listing: inout S3List.Listing) {
        for child in children.values {
            listing.appendDirectory(child.state)
        }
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
