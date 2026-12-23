import Foundation
import OmFileIO
import OmTime

extension OmFileSystemManager {
    /// All mutable directory nodes are confined to this actor. A handle pins the
    /// original descriptor for in-flight reads without retaining the inventory.
    final class LocalDirectory: Sendable {
        let fd: FileHandle?
        let inode: UInt64
        let reopenFile: @Sendable (LocalFile) async throws -> LocalFile?

        init(fd: FileHandle?, inode: UInt64, reopen: @escaping @Sendable (LocalFile) async throws -> LocalFile?) {
            self.fd = fd
            self.inode = inode
            self.reopenFile = reopen
            if fd != nil { OmFileSystemMetrics.fileLocalDirectoriesOpen.add(1, ordering: .relaxed) }
        }

        deinit {
            if fd != nil { OmFileSystemMetrics.fileLocalDirectoriesOpen.add(-1, ordering: .relaxed) }
        }
    }

    /// A payload type describes the contents. Listing a directory does not load them.
    struct File<Payload>: Sendable {
        var local: (file: LocalFile, directory: LocalDirectory)?
        var remote: OmRemoteFileWithContext?

        var name: String { local?.file.name ?? remote?.file.objectName ?? "" }

        func typed<T>() -> File<T> { File<T>(local: local, remote: remote) }

        func withLocal<R>(_ fn: (Payload) async throws -> R) async throws -> R? where Payload: OmFilePayload {
            guard let local else { return nil }
            return try await local.file.withRetry(in: local.directory) { file in
                try await fn(file.getPayload(ofType: Payload.self, in: local.directory))
            }
        }

        func with<R>(_ fn: (Payload) async throws -> R) async throws -> R? where Payload: OmFilePayload {
            if let result = try await withLocal(fn) { return result }
            return try await remote?.with(fn: fn)
        }
    }

    /// Nodes retain their identity across asynchronous listings. Each layout
    /// owns its typed entries and shares the same traversal API with path lookups.
    protocol Directory: AnyObject {
        init(prefix: String)
        var state: DirectoryState { get set }
        func child(_ name: String, create: Bool) -> (any Directory)?
        func eachChild(_ visit: (any Directory) -> Void)
        func prune()
        func acceptsFile(_ name: String) -> Bool
        func getFile(_ name: String) -> File<Void>?
        func setFile(_ file: File<Void>?, named name: String)
        func eachFile(_ visit: (File<Void>) -> Void)
        func finishChanges()
    }

    /// Refresh state shared by all typed directory layouts.
    struct DirectoryState {
        let prefix: String
        let name: String
        var local: LocalDirectory?
        var lastScan: Timestamp?
        var lastLocalAccess: Timestamp?
        var lastRelease = Timestamp(0)
        var remote: RemoteListing?

        init(prefix: String) {
            self.prefix = prefix
            let path = prefix.dropLast()
            self.name = String(path.suffix(from: path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex))
        }

        var present: Bool { local != nil || remote != nil }
    }

    /// Replacing this state detaches an in-flight listing from its old S3 prefix.
    final class RemoteListing {
        var lastValidated: Timestamp?
        var lastAccess: Timestamp?
        var waiters: [CheckedContinuation<Void, Error>]?

        init() { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(1, ordering: .relaxed) }
        deinit { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(-1, ordering: .relaxed) }
    }

    /// Parse a child name into its lookup key. Run times also need the date
    /// from the parent prefix. Return nil for names outside this layout.
    protocol DirectoryKey {
        associatedtype Value: Hashable
        static func directoryKey(_ name: String, in prefix: String) -> Value?
    }

    protocol Branch: Directory {
        associatedtype Key: DirectoryKey
        associatedtype Child: Directory
        var children: [Key.Value: Child] { get set }
    }

    final class KeyedDirectory<Key: DirectoryKey, Child: Directory>: Branch {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        var children = [Key.Value: Child]()
    }

    final class Root: Directory {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        let data = KeyedDirectory<DomainRegistry, DataTree>(prefix: "data/")
        let dataRun = KeyedDirectory<DomainRegistry, RunTree>(prefix: "data_run/")
        let dataSpatial = KeyedDirectory<DomainRegistry, SpatialTree>(prefix: "data_spatial/")

        func child(_ name: String, create: Bool) -> (any Directory)? {
            switch name {
            case "data": return data
            case "data_run": return dataRun
            case "data_spatial": return dataSpatial
            default: return nil
            }
        }

        func eachChild(_ visit: (any Directory) -> Void) {
            if data.state.present { visit(data) }
            if dataRun.state.present { visit(dataRun) }
            if dataSpatial.state.present { visit(dataSpatial) }
        }
    }

    final class DataTree: Branch {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        typealias Key = String
        var children = [String: VariableDirectory]()
        private(set) var staticFiles: StaticFiles?

        func child(_ name: String, create: Bool) -> (any Directory)? {
            guard name == "static" else { return keyedChild(name, create: create) }
            if create && staticFiles == nil { staticFiles = StaticFiles(prefix: state.prefix + "static/") }
            return staticFiles
        }

        func eachChild(_ visit: (any Directory) -> Void) {
            if let staticFiles { visit(staticFiles) }
            eachKeyedChild(visit)
        }

        func prune() {
            if staticFiles?.state.present == false { staticFiles = nil }
            pruneKeyedChildren()
        }
    }

    /// Named OM files outside the fixed slots, including additional static fields,
    /// run variables and seasonal bias corrections.
    protocol NamedOmFiles: Directory {
        associatedtype Payload
        var variables: [String: File<Payload>] { get set }
    }

    // Coordinates store latitude and longitude in separate child arrays.
    enum CoordinatesPayload {}

    final class StaticFiles: NamedOmFiles {
        var state: DirectoryState
        private let isDem90: Bool

        init(prefix: String) {
            state = DirectoryState(prefix: prefix)
            isDem90 = prefix == "data/copernicus_dem90/static/"
        }

        var variables = [String: File<OmFileLocalRemoteOmReader>]()
        private(set) var elevation: File<OmFileLocalRemoteOmReader>?
        private(set) var soilType: File<OmFileLocalRemoteOmReader>?
        private(set) var coordinates: File<CoordinatesPayload>?
        private(set) var weights: File<[Int]>?
        private(set) var latitudeLines = [Int: File<OmFileLocalRemoteOmReader>]()
        var meta: File<ModelUpdateMetaJson>?
        var grid: File<IconNativeGridPayload>?

        /// Each line covers one degree starting at its southern edge. Only
        /// canonical names map to an integer so distinct S3 keys cannot alias.
        private static func latitude(_ name: String) -> Int? {
            guard name.hasSuffix(".om") else { return nil }
            let digits = name.dropFirst(4).dropLast(3)
            guard let latitude = Int(digits), (-90..<90).contains(latitude),
                  digits == String(latitude) else { return nil }
            return latitude
        }

        func acceptsFile(_ name: String) -> Bool {
            if isDem90 && name.hasPrefix("lat_") { return Self.latitude(name) != nil }
            return name == "meta.json" || name == "grid.bin" || isNamedOmFile(name)
        }

        func getFile(_ name: String) -> File<Void>? {
            if name == "meta.json" { return meta?.typed() }
            if name == "grid.bin" { return grid?.typed() }
            if isDem90 && name.hasPrefix("lat_") {
                guard let latitude = Self.latitude(name) else { return nil }
                return latitudeLines[latitude]?.typed()
            }
            switch StaticOmFile(rawValue: name) {
            case .elevation: return elevation?.typed()
            case .soilType: return soilType?.typed()
            case .coordinates: return coordinates?.typed()
            case .weights: return weights?.typed()
            case nil: return getNamedOmFile(name)
            }
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name == "meta.json" { meta = file?.typed() }
            else if name == "grid.bin" { grid = file?.typed() }
            else if isDem90 && name.hasPrefix("lat_") {
                guard let latitude = Self.latitude(name) else { return }
                latitudeLines[latitude] = file?.typed()
            } else {
                switch StaticOmFile(rawValue: name) {
                case .elevation: elevation = file?.typed()
                case .soilType: soilType = file?.typed()
                case .coordinates: coordinates = file?.typed()
                case .weights: weights = file?.typed()
                case nil: setNamedOmFile(file, named: name)
                }
            }
        }

        func eachFile(_ visit: (File<Void>) -> Void) {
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

    typealias Day<Files: Directory> = KeyedDirectory<RunKey, Files>
    typealias Month<Files: Directory> = KeyedDirectory<DayKey, Day<Files>>
    typealias Year<Files: Directory> = KeyedDirectory<MonthKey, Month<Files>>

    final class RunTree: Branch {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<RunFiles>]()
        var latest: File<FullRunMetaJson>?
        func acceptsFile(_ name: String) -> Bool {
            name == "latest.json"
        }

        func getFile(_ name: String) -> File<Void>? {
            name == "latest.json" ? latest?.typed() : nil
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name == "latest.json" { latest = file?.typed() }
        }
        func eachFile(_ visit: (File<Void>) -> Void) {
            if let latest { visit(latest.typed()) }
        }
    }

    final class RunFiles: NamedOmFiles {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        var variables = [String: File<OmFileLocalRemoteOmReader>]()
        var meta: File<FullRunMetaJson>?
        func acceptsFile(_ name: String) -> Bool {
            name == "meta.json" || isNamedOmFile(name)
        }

        func getFile(_ name: String) -> File<Void>? {
            name == "meta.json" ? meta?.typed() : getNamedOmFile(name)
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name == "meta.json" { meta = file?.typed() }
            else { setNamedOmFile(file, named: name) }
        }

        func eachFile(_ visit: (File<Void>) -> Void) {
            if let meta { visit(meta.typed()) }
            eachNamedFile(visit)
        }
    }

    private static func isMetadata(_ name: String, stem: String) -> Bool {
        guard name.hasSuffix(".json"), name.hasPrefix(stem) else { return false }
        let suffix = name.dropFirst(stem.count).dropLast(5)
        return suffix.isEmpty || (suffix.first == "_" && suffix.count > 1)
    }

    final class SpatialTree: Branch {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        typealias Key = YearKey
        var children = [Int: Year<SpatialFiles>]()
        var metadata = [String: File<DataSpatialJson>]()
        func acceptsFile(_ name: String) -> Bool {
            OmFileSystemManager.isMetadata(name, stem: "latest") || OmFileSystemManager.isMetadata(name, stem: "in-progress")
        }

        func getFile(_ name: String) -> File<Void>? {
            name.hasSuffix(".json") ? metadata[name]?.typed() : nil
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name.hasSuffix(".json") { metadata[name] = file?.typed() }
        }
        func eachFile(_ visit: (File<Void>) -> Void) {
            for file in metadata.values { visit(file.typed()) }
        }
    }

    enum SpatialPayload {}
    final class SpatialFiles: Directory {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        var metadata = [String: File<DataSpatialJson>]()
        var timesteps = [Timestep: File<SpatialPayload>]()

        func acceptsFile(_ name: String) -> Bool {
            OmFileSystemManager.isMetadata(name, stem: "meta") || Timestep(name) != nil
        }

        func getFile(_ name: String) -> File<Void>? {
            if name.hasSuffix(".json") { return metadata[name]?.typed() }
            if let key = Timestep(name) { return timesteps[key]?.typed() }
            return nil
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name.hasSuffix(".json") { metadata[name] = file?.typed() }
            else if let key = Timestep(name) { timesteps[key] = file?.typed() }
        }

        func eachFile(_ visit: (File<Void>) -> Void) {
            for file in metadata.values { visit(file.typed()) }
            for file in timesteps.values { visit(file.typed()) }
        }
    }

    struct Timestep: Hashable {
        let validTime: Timestamp
        let suffix: String

        init?(_ name: String) {
            guard name.hasSuffix(".om"), let validTime = OmFileSystemManager.parseTime(name.prefix(15)) else { return nil }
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
        var chunks = [Int: File<Payload>]()
        var years = [Int: File<Payload>]()
        var master: File<Payload>?
        var rolling: File<Payload>?
        var chunkRange = 0..<0
        var yearRange = 0..<0

        func chunk(_ index: Int) -> File<Payload>? {
            chunkRange.contains(index) ? chunks[index] : nil
        }

        func year(_ year: Int) -> File<Payload>? { years[year] }

        mutating func updateRanges() {
            var first = Int.max
            var last = Int.min
            var localLast: Int?
            for (index, file) in chunks {
                first = min(first, index)
                last = max(last, index)
                if file.local != nil { localLast = max(localLast ?? index, index) }
            }
            // Remote history can fill gaps, but cannot extend a local forecast.
            chunkRange = chunks.isEmpty ? 0..<0 : first..<(localLast ?? last) + 1
            first = Int.max
            last = Int.min
            for year in years.keys {
                first = min(first, year)
                last = max(last, year)
            }
            yearRange = years.isEmpty ? 0..<0 : first..<last + 1
        }
    }

    typealias VariableDirectory = Series<OmFileLocalRemoteOmReader>

    final class Series<Payload: OmFilePayload>: NamedOmFiles {
        var state: DirectoryState
        init(prefix: String) { state = DirectoryState(prefix: prefix) }

        var variables = [String: File<Payload>]()
        var files = VariableFiles<Payload>()
        private var changed = false

        func acceptsFile(_ name: String) -> Bool {
            name == "rolling.om" || name == "linear_bias_seasonal.om" ||
                Self.number(name, "chunk_") != nil || Self.number(name, "year_") != nil || Self.number(name, "master_") != nil
        }

        func getFile(_ name: String) -> File<Void>? {
            if name == "master_0.om" { return files.master?.typed() }
            if name == "rolling.om" { return files.rolling?.typed() }
            if let n = Self.number(name, "chunk_"), let file = files.chunks[n], file.name == name { return file.typed() }
            if let n = Self.number(name, "year_"), let file = files.years[n], file.name == name { return file.typed() }
            return getNamedOmFile(name)
        }

        func setFile(_ file: File<Void>?, named name: String) {
            if name == "master_0.om" { files.master = file?.typed() }
            else if name == "rolling.om" { files.rolling = file?.typed() }
            else if let n = Self.number(name, "chunk_"), files.chunks[n].map({ $0.name == name }) ?? true {
                files.chunks[n] = file?.typed()
                changed = true
            } else if let n = Self.number(name, "year_"), files.years[n].map({ $0.name == name }) ?? true {
                files.years[n] = file?.typed()
                changed = true
            } else { setNamedOmFile(file, named: name) }
        }

        private static func number(_ name: String, _ prefix: String) -> Int? {
            guard name.hasPrefix(prefix), name.hasSuffix(".om"),
                  let n = Int(name.dropFirst(prefix.count).dropLast(3)), n < Int.max else { return nil }
            return n
        }

        func finishChanges() {
            guard changed else { return }
            files.updateRanges()
            changed = false
        }

        func eachFile(_ visit: (File<Void>) -> Void) {
            if let master = files.master { visit(master.typed()) }
            if let rolling = files.rolling { visit(rolling.typed()) }
            for file in files.chunks.values { visit(file.typed()) }
            for file in files.years.values { visit(file.typed()) }
            eachNamedFile(visit)
        }
    }
}

extension DomainRegistry: OmFileSystemManager.DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> DomainRegistry? {
        DomainRegistry(rawValue: name)
    }
}

extension String: OmFileSystemManager.DirectoryKey {
    static func directoryKey(_ name: String, in prefix: String) -> String? { name }
}

extension OmFileSystemManager.Directory {
    func child(_ name: String) -> (any OmFileSystemManager.Directory)? {
        child(name, create: false)
    }

    func child(_ name: String, create: Bool) -> (any OmFileSystemManager.Directory)? {
        nil
    }

    func eachChild(_ visit: (any OmFileSystemManager.Directory) -> Void) {}

    func prune() {}

    func acceptsFile(_ name: String) -> Bool { false }

    func getFile(_ name: String) -> OmFileSystemManager.File<Void>? { nil }

    func setFile(_ file: OmFileSystemManager.File<Void>?, named name: String) {}

    func eachFile(_ visit: (OmFileSystemManager.File<Void>) -> Void) {}

    func finishChanges() {}
}

extension OmFileSystemManager.Branch {
    func child(_ name: String, create: Bool) -> (any OmFileSystemManager.Directory)? {
        keyedChild(name, create: create)
    }

    func keyedChild(_ name: String, create: Bool) -> (any OmFileSystemManager.Directory)? {
        guard let key = Key.directoryKey(name, in: state.prefix) else { return nil }
        if let child = children[key] { return child }
        guard create else { return nil }
        let child = Child(prefix: state.prefix + name + "/")
        children[key] = child
        return child
    }

    func eachChild(_ visit: (any OmFileSystemManager.Directory) -> Void) {
        eachKeyedChild(visit)
    }

    func eachKeyedChild(_ visit: (any OmFileSystemManager.Directory) -> Void) {
        for child in children.values { visit(child) }
    }

    func prune() { pruneKeyedChildren() }

    func pruneKeyedChildren() {
        children = children.filter { $0.value.state.present }
    }
}

extension OmFileSystemManager.NamedOmFiles {
    func isNamedOmFile(_ name: String) -> Bool {
        name.utf8.count > 3 && name.hasSuffix(".om")
    }

    func getNamedOmFile(_ name: String) -> OmFileSystemManager.File<Void>? {
        if name.hasSuffix(".om") { return variables[String(name.dropLast(3))]?.typed() }
        return nil
    }

    func setNamedOmFile(_ file: OmFileSystemManager.File<Void>?, named name: String) {
        if name.hasSuffix(".om") { variables[String(name.dropLast(3))] = file?.typed() }
    }

    func eachNamedFile(_ visit: (OmFileSystemManager.File<Void>) -> Void) {
        for file in variables.values { visit(file.typed()) }
    }
}
