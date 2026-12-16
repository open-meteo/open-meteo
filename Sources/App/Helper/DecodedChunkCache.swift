import Synchronization

/// Decoded time series of neighbouring grid cells, shared by all locations of one API request.
///
/// Time series files compress `chunknLocations` neighbouring cells of one grid row into one chunk. Requests with
/// many nearby locations would otherwise decode the same chunk again for every location and variable.
/// Entries are removed in insertion order once `maxBytes` is exceeded.
///
/// Create one cache per request. Locations of a request are read one after another, but the cache is thread safe.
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
}
