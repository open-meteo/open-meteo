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
/// The filesystem actor owns a separate instance of this layout for each source.
/// Local scans and S3 listings never insert entries into each other's trees.
final class OpenMeteoFileTree<File: OmStoredFile>: OmDirectory {
    var state: File.State
    init(prefix: String) { state = File.State(prefix: prefix) }

    func eachFile(_ visit: (Never, File) -> Void) {}
    func fileKey(_ name: String) -> Never? { nil }
    func getFile(for key: Never) -> File? {}
    func setFile(_ file: File?, for key: Never) {}

    let data = KeyedDirectory<DomainRegistry, DataTree>(prefix: "data/")
    let dataRun = KeyedDirectory<DomainRegistry, RunTree>(prefix: "data_run/")
    let dataSpatial = KeyedDirectory<DomainRegistry, SpatialTree>(prefix: "data_spatial/")

    func child(_ name: String, create: Bool) -> (any OmDirectory<File>)? {
        switch name {
        case "data": return data
        case "data_run": return dataRun
        case "data_spatial": return dataSpatial
        default: return nil
        }
    }

    func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) -> String {
        var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, merging: remote, logger: logger)
        listing.appendDirectory(data.state)
        listing.appendDirectory(dataRun.state)
        listing.appendDirectory(dataSpatial.state)
        return listing.finish()
    }

    func eachChild(_ visit: (any OmDirectory<File>) -> Void) {
        if data.state.present { visit(data) }
        if dataRun.state.present { visit(dataRun) }
        if dataSpatial.state.present { visit(dataSpatial) }
    }
}

/// Parse a child name into its lookup key. Run times also need the date
/// from the parent prefix. Return nil for names outside this layout.
protocol DirectoryKey {
    associatedtype Value: Hashable
    static func directoryKey(_ name: String, in prefix: String) -> Value?
}

protocol Branch: OmDirectory {
    associatedtype Key: DirectoryKey
    associatedtype Child: OmDirectory<File>
    var children: [Key.Value: Child] { get set }
}

extension OpenMeteoFileTree {
    final class KeyedDirectory<Key: DirectoryKey, Child: OmDirectory<File>>: Branch {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        func eachFile(_ visit: (Never, File) -> Void) {}
        func fileKey(_ name: String) -> Never? { nil }
        func getFile(for key: Never) -> File? {}
        func setFile(_ file: File?, for key: Never) {}

        var children = [Key.Value: Child]()
    }

    final class DataTree: Branch {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        func eachFile(_ visit: (Never, File) -> Void) {}
        func fileKey(_ name: String) -> Never? { nil }
        func getFile(for key: Never) -> File? {}
        func setFile(_ file: File?, for key: Never) {}

        typealias Key = WeatherVariable
        var children = [WeatherVariable: VariableDirectory]()
        private(set) var staticFiles: StaticFiles?

        func child(_ name: String, create: Bool) -> (any OmDirectory<File>)? {
            guard name == "static" else { return keyedChild(name, create: create) }
            if create && staticFiles == nil { staticFiles = StaticFiles(prefix: state.prefix + "static/") }
            return staticFiles
        }

        func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) -> String {
            var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, merging: remote, logger: logger)
            if let staticFiles { listing.appendDirectory(staticFiles.state) }
            appendKeyedChildren(to: &listing)
            return listing.finish()
        }

        func eachChild(_ visit: (any OmDirectory<File>) -> Void) {
            if let staticFiles { visit(staticFiles) }
            eachKeyedChild(visit)
        }

        func prune() {
            if staticFiles?.state.present == false { staticFiles = nil }
            pruneKeyedChildren()
        }
    }

    final class StaticFiles: OmDirectory {
        var state: File.State
        private let isDem90: Bool

        init(prefix: String) {
            state = File.State(prefix: prefix)
            isDem90 = prefix == "data/copernicus_dem90/static/"
        }

        var variables = [String: File]()
        private(set) var elevation: File?
        private(set) var soilType: File?
        // Coordinates store latitude and longitude in separate child arrays.
        private(set) var coordinates: File?
        private(set) var weights: File?
        private(set) var latitudeLines = [Int: File]()
        var meta: File?
        var grid: File?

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

        func getFile(for key: FileKey) -> File? {
            switch key {
            case .meta: return meta
            case .grid: return grid
            case .latitude(let latitude): return latitudeLines[latitude]
            case .field(.elevation): return elevation
            case .field(.soilType): return soilType
            case .field(.coordinates): return coordinates
            case .field(.weights): return weights
            case .named(let name): return variables[name]
            }
        }

        func setFile(_ file: File?, for key: FileKey) {
            switch key {
            case .meta: meta = file
            case .grid: grid = file
            case .latitude(let latitude): latitudeLines[latitude] = file
            case .field(.elevation): elevation = file
            case .field(.soilType): soilType = file
            case .field(.coordinates): coordinates = file
            case .field(.weights): weights = file
            case .named(let name): variables[name] = file
            }
        }

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            var count = variables.count + latitudeLines.count
            if meta != nil { count += 1 }
            if grid != nil { count += 1 }
            if elevation != nil { count += 1 }
            if soilType != nil { count += 1 }
            if coordinates != nil { count += 1 }
            if weights != nil { count += 1 }
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            if let meta { await meta.appendXML(to: &listing, in: self) }
            if let grid { await grid.appendXML(to: &listing, in: self) }
            if let elevation { await elevation.appendXML(to: &listing, in: self) }
            if let soilType { await soilType.appendXML(to: &listing, in: self) }
            if let coordinates { await coordinates.appendXML(to: &listing, in: self) }
            if let weights { await weights.appendXML(to: &listing, in: self) }
            for line in latitudeLines.values { await line.appendXML(to: &listing, in: self) }
            for file in variables.values { await file.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            if let meta { visit(.meta, meta) }
            if let grid { visit(.grid, grid) }
            if let elevation { visit(.field(.elevation), elevation) }
            if let soilType { visit(.field(.soilType), soilType) }
            if let coordinates { visit(.field(.coordinates), coordinates) }
            if let weights { visit(.field(.weights), weights) }
            for (latitude, line) in latitudeLines { visit(.latitude(latitude), line) }
            for (name, file) in variables { visit(.named(name), file) }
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

    typealias Day<Files: OmDirectory<File>> = KeyedDirectory<RunKey, Files>
    typealias Month<Files: OmDirectory<File>> = KeyedDirectory<DayKey, Day<Files>>
    typealias Year<Files: OmDirectory<File>> = KeyedDirectory<MonthKey, Month<Files>>

    final class RunTree: Branch {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<RunFiles>]()
        var latest: File?

        enum FileKey: Hashable { case latest }

        func fileKey(_ name: String) -> FileKey? {
            name == "latest.json" ? .latest : nil
        }

        func getFile(for key: FileKey) -> File? {
            latest
        }

        func setFile(_ file: File?, for key: FileKey) {
            latest = file
        }

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            let count = latest == nil ? 0 : 1
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            appendKeyedChildren(to: &listing)
            if let latest { await latest.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            if let latest { visit(.latest, latest) }
        }
    }

    final class RunFiles: OmDirectory {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        var variables = [WeatherVariable: File]()
        var meta: File?

        enum FileKey: Hashable { case meta, variable(WeatherVariable) }

        func fileKey(_ name: String) -> FileKey? {
            if name == "meta.json" { return .meta }
            guard name.utf8.count > 3, name.hasSuffix(".om") else { return nil }
            return .variable(WeatherVariable(directoryName: String(name.dropLast(3))))
        }

        func getFile(for key: FileKey) -> File? {
            switch key {
            case .meta: return meta
            case .variable(let name): return variables[name]
            }
        }

        func setFile(_ file: File?, for key: FileKey) {
            switch key {
            case .meta: meta = file
            case .variable(let name): variables[name] = file
            }
        }

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            let count = variables.count + (meta == nil ? 0 : 1)
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            if let meta { await meta.appendXML(to: &listing, in: self) }
            for file in variables.values { await file.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            if let meta { visit(.meta, meta) }
            for (name, file) in variables { visit(.variable(name), file) }
        }
    }

    final class SpatialTree: Branch {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<SpatialFiles>]()
        var metadata = [String: File]()

        typealias FileKey = String

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".json") else { return nil }
            let stem = name.dropLast(5)
            if stem == "latest" || stem == "in-progress" { return name }
            if stem.hasPrefix("latest_") && stem.count > "latest_".count { return name }
            if stem.hasPrefix("in-progress_") && stem.count > "in-progress_".count { return name }
            return nil
        }

        func getFile(for key: FileKey) -> File? {
            metadata[key]
        }

        func setFile(_ file: File?, for key: FileKey) {
            metadata[key] = file
        }

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            let count = metadata.count
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            appendKeyedChildren(to: &listing)
            for file in metadata.values { await file.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            for (name, file) in metadata { visit(name, file) }
        }
    }

    final class SpatialFiles: OmDirectory {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        var metadata = [String: File]()
        var timesteps = [Timestep: File]()

        enum FileKey: Hashable { case meta(String), timestep(Timestep) }

        func fileKey(_ name: String) -> FileKey? {
            if let time = Timestep(name) { return .timestep(time) }
            guard name.hasSuffix(".json") else { return nil }
            let stem = name.dropLast(5)
            guard stem == "meta" || (stem.hasPrefix("meta_") && stem.count > "meta_".count) else { return nil }
            return .meta(name)
        }

        func getFile(for key: FileKey) -> File? {
            switch key {
            case .meta(let name): return metadata[name]
            case .timestep(let time): return timesteps[time]
            }
        }

        func setFile(_ file: File?, for key: FileKey) {
            switch key {
            case .meta(let name): metadata[name] = file
            case .timestep(let time): timesteps[time] = file
            }
        }

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            let count = metadata.count + timesteps.count
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            for file in metadata.values { await file.appendXML(to: &listing, in: self) }
            for file in timesteps.values { await file.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            for (name, file) in metadata { visit(.meta(name), file) }
            for (time, file) in timesteps { visit(.timestep(time), file) }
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

    /// One reference pins the entire inventory while a read is suspended.
    final class VariableIndexSnapshot: Sendable {
        private let chunks: [Int: File]
        private let years: [Int: File]
        let master: File?
        let rolling: File?
        let seasonalBias: File?
        let chunkRange: Range<Int>
        let yearRange: Range<Int>

        fileprivate init(_ directory: borrowing VariableDirectory) {
            chunks = directory.chunks
            years = directory.years
            master = directory.master
            rolling = directory.rolling
            seasonalBias = directory.seasonalBias
            chunkRange = directory.chunkRange
            yearRange = directory.yearRange
        }

        func chunk(_ index: Int) -> File? { chunks[index] }
        func year(_ year: Int) -> File? { years[year] }
    }

    final class VariableDirectory: OmDirectory {
        var state: File.State
        init(prefix: String) { state = File.State(prefix: prefix) }

        fileprivate private(set) var chunks = [Int: File]()
        fileprivate private(set) var years = [Int: File]()
        fileprivate private(set) var master: File?
        fileprivate private(set) var rolling: File?
        fileprivate private(set) var seasonalBias: File?
        fileprivate private(set) var chunkRange = 0..<0
        fileprivate private(set) var yearRange = 0..<0

        // Allocate once on the first read after a change. Each reader then retains
        // one snapshot instead of retaining the chunk and year dictionaries separately.
        private var cachedSnapshot: VariableIndexSnapshot?

        func snapshot() -> VariableIndexSnapshot {
            if let cachedSnapshot { return cachedSnapshot }
            let result = VariableIndexSnapshot(self)
            cachedSnapshot = result
            return result
        }

        enum FileKey: Hashable {
            case master, rolling, seasonalBias
            case chunk(Int), year(Int)
        }

        func fileKey(_ name: String) -> FileKey? {
            guard name.hasSuffix(".om") else { return nil }
            if name.hasPrefix("chunk_") {
                return parseOmFileIndex(name.dropFirst("chunk_".count).dropLast(3)).map(FileKey.chunk)
            }
            if name.hasPrefix("year_") {
                return parseOmFileIndex(name.dropFirst("year_".count).dropLast(3)).map(FileKey.year)
            }
            switch name {
            case "master_0.om": return .master
            case "rolling.om": return .rolling
            case "linear_bias_seasonal.om": return .seasonalBias
            default: return nil
            }
        }

        func getFile(for key: FileKey) -> File? {
            switch key {
            case .master: return master
            case .rolling: return rolling
            case .seasonalBias: return seasonalBias
            case .chunk(let n): return chunks[n]
            case .year(let n): return years[n]
            }
        }

        func setFile(_ file: File?, for key: FileKey) {
            // Drop our reference before mutation so only active readers force a dictionary copy.
            cachedSnapshot = nil
            switch key {
            case .master: master = file
            case .rolling: rolling = file
            case .seasonalBias: seasonalBias = file
            case .chunk(let n): Self.update(file, at: n, in: &chunks, range: &chunkRange)
            case .year(let n): Self.update(file, at: n, in: &years, range: &yearRange)
            }
        }

        private static func update(_ file: File?, at index: Int,
                                   in entries: inout [Int: File], range: inout Range<Int>) {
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

        nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String {
            var count = chunks.count + years.count
            if master != nil { count += 1 }
            if rolling != nil { count += 1 }
            if seasonalBias != nil { count += 1 }
            var listing = S3List.Listing(prefix: state.prefix, fileCount: count, merging: remote, logger: logger)
            if let master { await master.appendXML(to: &listing, in: self) }
            if let rolling { await rolling.appendXML(to: &listing, in: self) }
            for file in chunks.values { await file.appendXML(to: &listing, in: self) }
            for file in years.values { await file.appendXML(to: &listing, in: self) }
            if let seasonalBias { await seasonalBias.appendXML(to: &listing, in: self) }
            return listing.finish()
        }

        func eachFile(_ visit: (FileKey, File) -> Void) {
            if let master { visit(.master, master) }
            if let rolling { visit(.rolling, rolling) }
            for (index, file) in chunks { visit(.chunk(index), file) }
            for (year, file) in years { visit(.year(year), file) }
            if let seasonalBias { visit(.seasonalBias, seasonalBias) }
        }
    }
}

extension DomainRegistry: DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> DomainRegistry? {
        DomainRegistry(rawValue: name)
    }
}

extension WeatherVariable: DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> WeatherVariable? { .init(directoryName: name) }
}

extension Branch {
    func child(_ name: String, create: Bool) -> (any OmDirectory<File>)? {
        keyedChild(name, create: create)
    }

    func keyedChild(_ name: String, create: Bool) -> (any OmDirectory<File>)? {
        guard let key = Key.directoryKey(name, in: state.prefix) else { return nil }
        if let child = children[key] { return child }
        guard create else { return nil }
        let child = Child(prefix: state.prefix + name + "/")
        children[key] = child
        return child
    }

    func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) -> String {
        var listing = S3List.Listing(prefix: state.prefix, fileCount: 0, merging: remote, logger: logger)
        appendKeyedChildren(to: &listing)
        return listing.finish()
    }

    func appendKeyedChildren(to listing: inout S3List.Listing) {
        for child in children.values {
            listing.appendDirectory(child.state)
        }
    }

    func eachChild(_ visit: (any OmDirectory<File>) -> Void) {
        eachKeyedChild(visit)
    }

    func eachKeyedChild(_ visit: (any OmDirectory<File>) -> Void) {
        for child in children.values { visit(child) }
    }

    func prune() { pruneKeyedChildren() }

    func pruneKeyedChildren() {
        children = children.filter { $0.value.state.present }
    }
}

/// Each index must identify exactly one object. Int.max cannot have an exclusive upper bound.
func parseOmFileIndex(_ digits: Substring) -> Int? {
    if digits.hasPrefix("0") { return digits == "0" ? 0 : nil }
    guard !digits.hasPrefix("+"), !digits.hasPrefix("-0"),
          let index = Int(digits), index < Int.max else { return nil }
    return index
}
