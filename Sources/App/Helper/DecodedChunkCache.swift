import Synchronization

/// Decoded time series of neighbouring grid cells, shared by all locations of one API request.
///
/// Time series files compress `chunknLocations` neighbouring cells of one grid row into one chunk. Requests with
/// many nearby locations would otherwise decode the same chunk again for every location and variable.
/// Entries are removed in insertion order once `maxBytes` is exceeded.
///
/// Create one cache per request. Locations of a request are read one after another, but the cache is thread safe.
/// It also keeps the series directory of each variable read by the request, see `series(_:)`.
final class DecodedChunkCache: Sendable {
    struct Key: Hashable {
        let domain: DomainRegistry
        let variable: String
        let ensembleMember: Int
        let previousDay: Int
        let timeChunk: Int
        /// First grid cell of the decoded row segment
        let segmentStart: Int
        /// Time steps read from the file
        let fileTime: Range<Int>
    }

    private struct State {
        var entries = [Key: [Float]]()
        /// Keys in insertion order. Entries before `oldest` were already removed.
        var order = [Key]()
        var oldest = 0
        var bytes = 0
    }

    private let state = Mutex(State())

    /// Upper bound for the decoded data kept in memory
    let maxBytes: Int

    init(maxBytes: Int = 64 * 1024 * 1024) {
        self.maxBytes = maxBytes
    }

    func get(_ key: Key) -> [Float]? {
        state.withLock { $0.entries[key] }
    }

    func insert(_ key: Key, _ data: [Float]) {
        let size = data.count * MemoryLayout<Float>.stride
        state.withLock { state in
            guard state.entries[key] == nil else {
                return
            }
            state.entries[key] = data
            state.order.append(key)
            state.bytes += size
            while state.bytes > maxBytes, state.oldest < state.order.count {
                if let removed = state.entries.removeValue(forKey: state.order[state.oldest]) {
                    state.bytes -= removed.count * MemoryLayout<Float>.stride
                }
                state.oldest += 1
            }
            if state.oldest >= 1024, state.oldest * 2 >= state.order.count {
                state.order.removeFirst(state.oldest)
                state.oldest = 0
            }
        }
    }

    /// Number of bytes currently held
    var bytes: Int {
        state.withLock { $0.bytes }
    }

    /// File name and series directory of a variable, resolved once per request.
    /// Locations of a request then read one version of each directory listing, and parallel requests do not
    /// all queue on the lock of the shared lookup in `OmFileSystemManager`.
    struct ResolvedSeries: @unchecked Sendable {
        /// Name of the series directory, `omFileName.file` of the variable
        let file: String
        /// Nil if no file stores this series
        let directory: OmFileSystemManager.SeriesDirectory?
    }

    struct SeriesKey<Variable: Hashable>: Hashable {
        let domain: DomainRegistry
        let variable: Variable
        let ensembleMember: Int
        let previousDay: Int
    }

    /// Resolved series of one variable type. Only accessed while holding `seriesTables`.
    private final class SeriesTable<Variable: Hashable>: @unchecked Sendable {
        var entries = [SeriesKey<Variable>: ResolvedSeries]()
    }

    /// One `SeriesTable` per variable type, so keys keep their static type and are not converted to strings
    private let seriesTables = Mutex<[ObjectIdentifier: any AnyObject & Sendable]>([:])

    func series<Variable: Hashable>(_ key: SeriesKey<Variable>) -> ResolvedSeries? {
        seriesTables.withLock { tables in
            guard let table = tables[ObjectIdentifier(Variable.self)] else {
                return nil
            }
            return unsafeDowncast(table, to: SeriesTable<Variable>.self).entries[key]
        }
    }

    /// Keep the first resolved series of a key. Returns the stored one.
    func insert<Variable: Hashable>(_ key: SeriesKey<Variable>, _ series: ResolvedSeries) -> ResolvedSeries {
        seriesTables.withLock { tables in
            let id = ObjectIdentifier(Variable.self)
            let table: SeriesTable<Variable>
            if let existing = tables[id] {
                table = unsafeDowncast(existing, to: SeriesTable<Variable>.self)
            } else {
                table = SeriesTable<Variable>()
                tables[id] = table
            }
            if let stored = table.entries[key] {
                return stored
            }
            table.entries[key] = series
            return series
        }
    }
}
