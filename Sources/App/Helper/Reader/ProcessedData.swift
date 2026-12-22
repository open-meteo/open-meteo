/// Flat [location, member, time] data. A rectangular grid uses [y, x, member, time],
/// with x varying fastest within a row. Point lists keep their original request order.
struct ProcessedData {
    struct GridPoint: Sendable {
        let x: Int
        let y: Int
    }

    struct Grid: Equatable {
        let x: Range<Int>
        let y: Range<Int>

        init?(point: GridPoint) {
            guard point.x >= 0, point.y >= 0, point.x < Int.max, point.y < Int.max else { return nil }
            x = point.x..<(point.x + 1)
            y = point.y..<(point.y + 1)
        }

        /// A window can cut through rows, contain holes or cross a longitude wrap.
        /// Only attach grid coordinates when every point fits a complete rectangle.
        init?(points: [GridPoint]) {
            guard let first = points.first, first.x >= 0, first.y >= 0 else { return nil }
            let width = points.firstIndex { $0.y != first.y } ?? points.count
            let height = points.count / width
            guard points.count.isMultiple(of: width), first.x <= Int.max - width, first.y <= Int.max - height else { return nil }
            for (index, point) in points.enumerated() {
                guard point.x == first.x + index % width, point.y == first.y + index / width else { return nil }
            }
            x = first.x..<(first.x + width)
            y = first.y..<(first.y + height)
        }
    }

    let data: [Float]
    let nLocations: Int
    let nMembers: Int
    let time: TimerangeDt
    let unit: SiUnit
    let grid: Grid?

    var nTime: Int { time.count }

    init(data: [Float], nLocations: Int, nMembers: Int, time: TimerangeDt, unit: SiUnit, grid: Grid? = nil) throws {
        guard nLocations > 0, nMembers > 0, nMembers <= Int.max / nLocations,
              time.count >= 0, time.count <= Int.max / nLocations / nMembers,
              data.count == nLocations * nMembers * time.count else {
            throw ForecastApiError.generic(message: "Invalid processed dimensions")
        }
        if let grid, grid.x.count * grid.y.count != nLocations {
            throw ForecastApiError.generic(message: "Grid does not match location count")
        }
        self.data = data
        self.nLocations = nLocations
        self.nMembers = nMembers
        self.time = time
        self.unit = unit
        self.grid = grid
    }

    func series(location: Int, member: Int) throws -> ArraySlice<Float> {
        guard (0..<nLocations).contains(location), (0..<nMembers).contains(member) else {
            throw ForecastApiError.generic(message: "Invalid location or ensemble member")
        }
        let start = (location * nMembers + member) * nTime
        return data[start..<(start + nTime)]
    }

    /// A time-aligned view before unit conversion or daily reduction.
    func series(location: Int, member: Int, time requested: TimerangeDt) throws -> ArraySlice<Float> {
        let delta = requested.range.lowerBound.timeIntervalSince1970 - time.range.lowerBound.timeIntervalSince1970
        guard time.dtSeconds > 0, requested.dtSeconds == time.dtSeconds, delta >= 0,
              delta.isMultiple(of: time.dtSeconds), requested.range.upperBound <= time.range.upperBound else {
            throw ForecastApiError.generic(message: "Incompatible processed time range")
        }
        let values = try series(location: location, member: member)
        let start = values.startIndex + delta / time.dtSeconds
        guard start <= values.endIndex, requested.count <= values.endIndex - start else {
            throw ForecastApiError.generic(message: "Invalid processed time range")
        }
        return values[start..<(start + requested.count)]
    }

    /// Absolute grid indices, including the origin of a requested subgrid.
    func series(x: Int, y: Int, member: Int) throws -> ArraySlice<Float> {
        guard let grid, grid.x.contains(x), grid.y.contains(y) else {
            throw ForecastApiError.generic(message: "Point outside processed grid")
        }
        let location = (y - grid.y.lowerBound) * grid.x.count + (x - grid.x.lowerBound)
        return try series(location: location, member: member)
    }
}
