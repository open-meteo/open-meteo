import OmFileFormat
import OmFileIO

/// Group only native inputs with the same storage, variable, run and final time window.
/// Files in a series may use different chunk sizes, so partition the points per file.
final class SpatialReadPlanner {
    struct File: Sendable {
        let reader: any OmFileReaderArrayProtocol<Float>
        let offsets: OmFileSplitter.TimeOffsets
    }

    struct Key: Hashable {
        let storage: ObjectIdentifier
        let domain: DomainRegistry
        let nx: Int
        let ny: Int
        let nMembers: Int
        let fileLength: Int
        let master: Range<Timestamp>?
        let variable: String
        let time: TimerangeDtAndSettings
        let run: Timestamp?
    }

    private struct Source: Sendable {
        let splitter: OmFileSplitter
        let variable: String
        let time: TimerangeDtAndSettings
        let run: IsoDateTime?

        func key(time: TimerangeDt) -> Key {
            Key(storage: splitter.storageID, domain: splitter.domain, nx: splitter.nx, ny: splitter.ny,
                nMembers: splitter.nMembers, fileLength: splitter.nTimePerFile, master: splitter.masterTimeRange,
                variable: variable, time: self.time.with(time: time), run: run?.toTimestamp())
        }
    }

    private struct Point {
        let x: Int
        let y: Int
        let input: NativeRead
    }

    private let schedule: SpatialSchedule?
    private let windowEnd: Int
    private(set) var blockCount = 0

    init(schedule: SpatialSchedule?, windowEnd: Int) {
        self.schedule = schedule
        self.windowEnd = windowEnd
    }

    private var candidates: [(Source, Point)] = []

    func add(_ input: NativeRead, position: Int, splitter: OmFileSplitter, variable: String, time: TimerangeDtAndSettings, run: IsoDateTime?) {
        guard splitter.nx > 0, position >= 0, position / splitter.nx < splitter.ny else { return }
        let source = Source(splitter: splitter, variable: variable, time: time, run: run)
        candidates.append((source, Point(x: position % splitter.nx, y: position / splitter.nx, input: input)))
    }

    func prepare(in batch: NativePreparation, limiter: LimitedConcurrencyExecutor) async throws {
        var indices = [Key: Int]()
        var sources = [Source]()
        var groups = [[Point]]()
        for (source, point) in candidates where point.input.needsPreparation {
            let key = source.key(time: point.input.time)
            if let index = indices[key] {
                groups[index].append(point)
            } else {
                indices[key] = groups.count
                sources.append(Source(splitter: source.splitter, variable: source.variable, time: key.time, run: source.run))
                groups.append([point])
            }
        }
        candidates.removeAll()
        let jobs = groups.indices.filter { groups[$0].count > 1 || schedule?.contains(sources[$0].splitter) == true }
        guard !jobs.isEmpty else { return }
        let requests = sources
        let files = try await jobs.mapConcurrent(nConcurrent: limiter.maxConcurrency) { index in
            let source = requests[index]
            return try await limiter.execute {
                try Task.checkCancellation()
                return try await source.splitter.spatialFiles(variable: source.variable, time: source.time, run: source.run)
            }
        }
        for (index, files) in zip(jobs, files) {
            guard let files else { continue }
            let source = sources[index]
            let points = groups[index]
            let nx = source.splitter.nx
            let ny = source.splitter.ny
            let members = source.time.ensemble.count
            var parts = [[Part]](repeating: [], count: points.count)
            var tiles = [Tile: TilePoints]()
            var chunkSize: (Int, Int) = (0, 0)
            let key = source.key(time: source.time.time)
            for (fileIndex, file) in files.enumerated() {
                guard let layout = try Layout(file.reader, nx: nx, ny: ny, members: members) else { continue }
                // Adjacent time files usually share a spatial layout. Reuse both
                // the point groups and their bounding boxes until the layout changes.
                if chunkSize != (layout.chunkX, layout.chunkY) {
                    chunkSize = (layout.chunkX, layout.chunkY)
                    tiles.removeAll(keepingCapacity: true)
                    for (i, point) in points.enumerated() {
                        let tile = Tile(x: point.x / layout.chunkX, y: point.y / layout.chunkY)
                        tiles[tile, default: TilePoints()].append(i, point)
                    }
                }
                for (id, tile) in tiles {
                    let local = tile.rectangle
                    let slot = schedule?.slot(source: key, splitter: source.splitter, fileIndex: fileIndex,
                                              offsets: file.offsets, layout: layout, tile: id, local: local, windowEnd: windowEnd)
                    let rect = slot?.rectangle ?? local
                    let block: Block
                    if let values = slot?.values {
                        block = .cached(values)
                    } else {
                        let read = batch.register(time: source.time.time) { _, _ in
                            try await layout.prepare(file: file, rect: rect, nx: nx)
                        }
                        blockCount += 1
                        read.retainDecodedBlock()
                        block = .read(read, slot)
                    }
                    for i in tile.indices {
                        let pixel = (points[i].y - rect.y) * rect.width + points[i].x - rect.x
                        parts[i].append(Part(block: block, pixel: pixel, levels: layout.levels,
                                             replicate: layout.rank == 3, destination: file.offsets.array))
                    }
                }
            }
            for i in points.indices { points[i].input.bindSpatial(parts[i]) }
        }
    }

    enum Block {
        case read(NativeRead, SpatialSchedule.Slot?)
        case cached([Float])

        func decodedBlock() async throws -> [Float] {
            switch self {
            case .cached(let values): return values
            case .read(let input, let slot):
                let values = try await input.decodedBlock()
                if let slot, slot.values == nil { slot.values = values }
                return values
            }
        }
    }

    /// A member's samples in a decoded [y, x, member, time] rectangle.
    struct Part {
        let block: Block
        let pixel: Int
        let levels: Int
        let replicate: Bool
        let destination: Range<Int>

        func copy(member: Int, window: Range<Int>, into output: inout [Float]) async throws {
            let level = replicate ? 0 : member
            let overlap = destination.clamped(to: window)
            guard level < levels, !overlap.isEmpty else { return }
            let data = try await block.decodedBlock()
            let offset = (pixel * levels + level) * destination.count + (overlap.lowerBound - destination.lowerBound)
            guard offset >= 0, offset <= data.count, overlap.count <= data.count - offset else {
                throw ForecastApiError.generic(message: "Invalid spatial read dimensions")
            }
            let start = overlap.lowerBound - window.lowerBound
            output.replaceSubrange(start..<(start + overlap.count), with: data[offset..<(offset + overlap.count)])
        }
    }

    struct Tile: Hashable {
        let x: Int
        let y: Int
    }

    private struct TilePoints {
        private(set) var indices = [Int]()
        private var x0 = Int.max, x1 = 0, y0 = Int.max, y1 = 0

        mutating func append(_ index: Int, _ point: Point) {
            indices.append(index)
            x0 = min(x0, point.x)
            x1 = max(x1, point.x)
            y0 = min(y0, point.y)
            y1 = max(y1, point.y)
        }

        var rectangle: Rectangle {
            Rectangle(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
        }
    }

    struct Rectangle: Sendable {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    struct Layout: Sendable, Hashable {
        let rank: Int
        let chunkX: Int
        let chunkY: Int
        let levels: Int
        let stride: Int

        init?(_ reader: any OmFileReaderArrayProtocol<Float>, nx: Int, ny: Int, members: Int) throws {
            rank = Int(clamping: reader.getDimensionsCount())
            switch rank {
            case 2:
                let dims: InlineArray<2, UInt64> = reader.getDimensionsInline()
                let chunk: InlineArray<2, UInt64> = reader.getChunkDimensionsInline()
                let points = UInt64(nx) * UInt64(ny)
                guard points > 0, dims[0] % points == 0, let stored = Int(exactly: dims[0] / points), stored > 0 else { return nil }
                stride = stored
                levels = min(stored, members)
                // A flattened member dimension can only span points when the full stride is requested.
                let width = chunk[0] / UInt64(stored)
                chunkX = stored == levels && width > 0 && chunk[0] % UInt64(stored) == 0 && UInt64(nx) % width == 0 ? Int(width) : 1
                chunkY = 1
            case 3:
                let dimensions: InlineArray<3, UInt64> = reader.getDimensionsInline()
                let chunks: InlineArray<3, UInt64> = reader.getChunkDimensionsInline()
                guard dimensions[0] == ny, dimensions[1] == nx else { return nil }
                chunkX = Int(clamping: chunks[1])
                chunkY = Int(clamping: chunks[0])
                levels = 1
                stride = 1
            case 4:
                let dimensions: InlineArray<4, UInt64> = reader.getDimensionsInline()
                let chunks: InlineArray<4, UInt64> = reader.getChunkDimensionsInline()
                guard dimensions[0] == ny, dimensions[1] == nx else { return nil }
                chunkX = Int(clamping: chunks[1])
                chunkY = Int(clamping: chunks[0])
                levels = min(members, Int(clamping: dimensions[2]))
                stride = levels
            default:
                throw ForecastApiError.generic(message: "Unsupported spatial read rank")
            }
            guard chunkX > 0, chunkY > 0, levels > 0 else {
                throw ForecastApiError.generic(message: "Invalid spatial chunk dimensions")
            }
        }

        func prepare(file: File, rect: Rectangle, nx: Int) async throws -> NativeRead.Decode {
            let t = UInt64(file.offsets.file.lowerBound)
            let n = UInt64(file.offsets.file.count)
            let x = UInt64(rect.x), y = UInt64(rect.y)
            let width = UInt64(rect.width), height = UInt64(rect.height)
            switch rank {
            case 2:
                let offset: InlineArray<2, UInt64> = [UInt64(rect.y * nx + rect.x) * UInt64(stride), t]
                let plan = try await file.reader.readPrepared(offset: offset, count: [width * UInt64(levels), n])
                return { try await plan.read() }
            case 3:
                let offset: InlineArray<3, UInt64> = [y, x, t]
                let plan = try await file.reader.readPrepared(offset: offset, count: [height, width, n])
                return { try await plan.read() }
            default:
                let offset: InlineArray<4, UInt64> = [y, x, 0, t]
                let plan = try await file.reader.readPrepared(offset: offset, count: [height, width, UInt64(levels), n])
                return { try await plan.read() }
            }
        }
    }
}
