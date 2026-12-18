/// Traverse the already selected model cells without constructing any variable dependencies.
protocol SpatialPositionProvider {
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void)
}

extension SpatialPositionProvider {
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {}
}

/// Owned by one response writer. Schedule native rectangles across the entire
/// request, but keep graph construction and serialization in bounded input order.
final class SpatialSchedule {
    typealias Rectangle = SpatialReadPlanner.Rectangle
    typealias Tile = SpatialReadPlanner.Tile

    private struct Grid: Hashable {
        let storage: ObjectIdentifier
        let domain: DomainRegistry
        let nx: Int
        let ny: Int

        init(_ splitter: OmFileSplitter) {
            storage = splitter.storageID
            domain = splitter.domain
            nx = splitter.nx
            ny = splitter.ny
        }
    }

    private struct Point: Equatable {
        let x: Int
        let y: Int
        let index: Int
    }

    private struct Extent {
        var rectangle: Rectangle
        var last: Int

        mutating func include(_ point: Point) {
            let x = min(rectangle.x, point.x)
            let y = min(rectangle.y, point.y)
            rectangle = Rectangle(x: x, y: y,
                                  width: max(rectangle.x + rectangle.width, point.x + 1) - x,
                                  height: max(rectangle.y + rectangle.height, point.y + 1) - y)
            last = point.index
        }
    }

    private final class Partition {
        private var points = [Point]()
        private var tiles = [Tile: Extent]()
        private let width: Int
        private var alternate = [Tile: [Tile: Extent]]()

        init(width: Int) { self.width = width }

        func append(_ point: Point) {
            // Hourly and daily readers often reference the same underlying cell.
            guard points.last != point else { return }
            points.append(point)
            Self.insert(point, into: &tiles, width: width, height: 1)
        }

        private static func insert(_ point: Point, into tiles: inout [Tile: Extent], width: Int, height: Int) {
            let tile = Tile(x: point.x / width, y: point.y / height)
            let cell = Rectangle(x: point.x, y: point.y, width: 1, height: 1)
            tiles[tile, default: Extent(rectangle: cell, last: point.index)].include(point)
        }

        func extent(for tile: Tile, width: Int, height: Int) -> Extent? {
            if self.width == width && height == 1 { return tiles[tile] }
            // Avoid rescanning the request on every window when archive and
            // forecast files alternate layouts. Bound extra indexes per grid.
            let size = Tile(x: width, y: height)
            if let partition = alternate[size] { return partition[tile] }
            guard alternate.count < 3 else { return nil }
            var partition = [Tile: Extent]()
            for point in points { Self.insert(point, into: &partition, width: width, height: height) }
            alternate[size] = partition
            return partition[tile]
        }
    }

    private struct BlockKey: Hashable {
        let source: SpatialReadPlanner.Key
        let fileIndex: Int
        let fileRange: Range<Int>
        let destination: Range<Int>
        let layout: SpatialReadPlanner.Layout
        let tile: Tile
    }

    /// Only a decoded float buffer crosses a window boundary. Never retain an
    /// unevaluated graph, a file handle or a prefetch operation here.
    final class Slot {
        let rectangle: Rectangle
        let bytes: Int
        var values: [Float]?

        init(rectangle: Rectangle, bytes: Int) {
            self.rectangle = rectangle
            self.bytes = bytes
        }
    }

    private var grids = [Grid: Partition]()
    private var blocks = [BlockKey: Slot]()
    private var expiring = [Int: [BlockKey]]()
    private(set) var remaining: Int
    private(set) var hits = 0

    /// Bound extra float storage independently of look-ahead. Oversized reads
    /// fall back to the current window, never widening a rectangle without space.
    init?<Model>(_ request: ForecastapiResult<Model>, byteLimit: Int) throws {
        guard byteLimit > 0 else { return nil }
        remaining = byteLimit
        for (index, location) in request.results.enumerated() {
            try Task.checkCancellation()
            for model in location.results {
                model.visitGridPoints { splitter, position in
                    guard splitter.nx > 0, splitter.chunknLocations > 0, position >= 0,
                          position / splitter.nx < splitter.ny else { return }
                    let grid = Grid(splitter)
                    let point = Point(x: position % splitter.nx, y: position / splitter.nx, index: index)
                    if let partition = grids[grid] {
                        partition.append(point)
                    } else {
                        let partition = Partition(width: splitter.chunknLocations)
                        partition.append(point)
                        grids[grid] = partition
                    }
                }
            }
        }
        if grids.isEmpty { return nil }
    }

    func contains(_ splitter: OmFileSplitter) -> Bool { grids[Grid(splitter)] != nil }

    func slot(source: SpatialReadPlanner.Key, splitter: OmFileSplitter, fileIndex: Int,
              offsets: OmFileSplitter.TimeOffsets, layout: SpatialReadPlanner.Layout,
              tile: Tile, local: Rectangle, windowEnd: Int) -> Slot? {
        guard let extent = grids[Grid(splitter)]?.extent(for: tile, width: layout.chunkX, height: layout.chunkY) else { return nil }
        let rect = extent.rectangle
        // A reader without scheduling metadata may still join a local group.
        guard rect.x <= local.x, rect.y <= local.y, rect.x + rect.width >= local.x + local.width,
              rect.y + rect.height >= local.y + local.height else { return nil }
        let key = BlockKey(source: source, fileIndex: fileIndex, fileRange: offsets.file,
                           destination: offsets.array, layout: layout, tile: tile)
        if let slot = blocks[key] {
            if slot.values != nil { hits += 1 }
            return slot
        }
        // Also bound bookkeeping for very short series with many variables.
        guard extent.last >= windowEnd, blocks.count < 4096, !offsets.file.isEmpty,
              rect.width <= remaining / MemoryLayout<Float>.stride / rect.height / layout.levels / offsets.file.count else { return nil }
        let bytes = rect.width * rect.height * layout.levels * offsets.file.count * MemoryLayout<Float>.stride
        let slot = Slot(rectangle: rect, bytes: bytes)
        remaining -= bytes
        blocks[key] = slot
        expiring[extent.last, default: []].append(key)
        return slot
    }

    func release(through index: Int) {
        guard let keys = expiring.removeValue(forKey: index) else { return }
        for key in keys {
            if let slot = blocks.removeValue(forKey: key) { remaining += slot.bytes }
        }
    }
}
