import Foundation

extension Array3DFastTime {
    /// Fill in missing data by interpolating using different interpolation types
    ///
    /// Important: Backwards sums like precipitation must be deaveraged before AND should already have a corrected sum. The interpolation code will simply copy the array value of the next element WITHOUT dividing by `dt`. Meaning a 6 hour precipitation value should be divided by 2 before, to preserve the sum correctly
    ///
    /// interpolate missing steps.. E.g. `DDDDDD-D-D-D-D-D`
    /// Automatically detects data spacing `--D--D--D` for deaveraging or backfilling
    mutating func interpolateInplace(type: ReaderInterpolation, time: TimerangeDt, grid: any Gridable, locationRange: any RandomAccessCollection<Int>) {
        precondition(nTime == time.count)
        data.interpolateInplace(type: type, time: time, grid: grid, locationRange: locationRange)
    }
}
extension Array2DFastTime {
    /// Fill in missing data by interpolating using different interpolation types
    ///
    /// Important: Backwards sums like precipitation must be deaveraged before AND should already have a corrected sum. The interpolation code will simply copy the array value of the next element WITHOUT dividing by `dt`. Meaning a 6 hour precipitation value should be divided by 2 before, to preserve the sum correctly
    ///
    /// interpolate missing steps.. E.g. `DDDDDD-D-D-D-D-D`
    /// Automatically detects data spacing `--D--D--D` for deaveraging or backfilling
    mutating func interpolateInplace(type: ReaderInterpolation, time: TimerangeDt, grid: any Gridable, locationRange: any RandomAccessCollection<Int>) {
        precondition(nTime == time.count)
        data.interpolateInplace(type: type, time: time, grid: grid, locationRange: locationRange)
    }

}

extension Array where Element == Float {
    /// Fill in missing data by interpolating using different interpolation types
    ///
    /// Important: Backwards sums like precipitation must be deaveraged before AND should already have a corrected sum. The interpolation code will simply copy the array value of the next element WITHOUT dividing by `dt`. Meaning a 6 hour precipitation value should be divided by 2 before, to preserve the sum correctly
    ///
    /// interpolate missing steps.. E.g. `DDDDDD-D-D-D-D-D`
    /// Automatically detects data spacing `--D--D--D` for deaveraging or backfilling
    mutating func interpolateInplace(type: ReaderInterpolation, time: TimerangeDt, grid: any Gridable, locationRange: any RandomAccessCollection<Int>) {
        switch type {
        case .linear:
            interpolateInplaceLinear(nTime: time.count)
        case .linearDegrees:
            interpolateInplaceLinearDegrees(nTime: time.count)
        case .hermite(let bounds):
            interpolateInplaceHermite(nTime: time.count, bounds: bounds)
        case .solar_backwards_averaged:
            interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: locationRange)
        case .solar_backwards_missing_not_averaged:
            interpolateInplaceSolarSatellite(time: time, grid: grid, locationRange: locationRange)
        case .solar_direct_backwards_averaged:
            interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: locationRange, direct: true)
        case .solar_direct_backwards_missing_not_averaged:
            interpolateInplaceSolarSatellite(time: time, grid: grid, locationRange: locationRange, direct: true)
        case .backwards_sum:
            interpolateInplaceBackwards(nTime: time.count, isSummation: true)
        case .backwards, .backwards_max:
            interpolateInplaceBackwards(nTime: time.count, isSummation: false)
        }
    }

    /// Interpolate missing values, but taking the next valid value
    /// Automatically detects data spacing. e.g. `--D--D--D` and correctly backfills
    mutating func interpolateInplaceBackwards(nTime: Int, isSummation: Bool) {
        precondition(nTime <= self.count)
        precondition(self.count % nTime == 0)
        let nLocations = self.count / nTime
        for l in 0..<nLocations {
            /// Find the first valid value. This might be adjusted due to data spacing
            var firstValid = nTime
            for t in 0..<nTime {
                guard !self[l * nTime + t].isNaN else {
                    continue
                }
                if firstValid == nTime {
                    firstValid = t
                    continue
                }
                // 1 = no spacing
                // 2 = -D-D-D
                // 3 = --D--D--D
                firstValid = Swift.max(firstValid - (t - firstValid - 1), 0)
                break
            }

            var previousIndex = firstValid - 1
            for t in firstValid..<nTime {
                guard self[l * nTime + t].isNaN else {
                    previousIndex = t
                    continue
                }
                // Seek next valid value
                for t2 in t..<nTime {
                    let value = self[l * nTime + t2]
                    guard !value.isNaN else {
                        continue
                    }
                    // Fill up all values until the first valid value
                    for t in t...t2 {
                        self[l * nTime + t] = isSummation ? value / Float(t2 - previousIndex) : value
                    }
                    break
                }
            }
        }
    }

    /// Interpolate missing values by seeking for the next valid value and perform a linear interpolation
    mutating func interpolateInplaceLinear(nTime: Int) {
        precondition(nTime <= self.count)
        precondition(self.count % nTime == 0)
        let nLocations = self.count / nTime
        for l in 0..<nLocations {
            /// Previous value that was not NaN
            var previousValue = Float.nan
            var previousIndex = 0
            for t in 0..<nTime {
                guard self[l * nTime + t].isNaN else {
                    previousValue = self[l * nTime + t]
                    previousIndex = t
                    continue
                }
                // Seek next valid value
                for t2 in t..<nTime {
                    let value = self[l * nTime + t2]
                    guard !value.isNaN else {
                        continue
                    }
                    // Fill up all values until the first valid value
                    for t in t..<t2 {
                        /// Calculate fraction from 0-1 for linear interpolation
                        let fraction = Float(t - previousIndex) / Float(t2 - previousIndex)
                        self[l * nTime + t] = value * fraction + previousValue * (1 - fraction)
                    }
                    break
                }
            }
        }
    }

    /// Interpolate missing values by seeking for the next valid value and perform a linear interpolation
    mutating func interpolateInplaceLinearDegrees(nTime: Int) {
        precondition(nTime <= self.count)
        precondition(self.count % nTime == 0)
        let nLocations = self.count / nTime
        for l in 0..<nLocations {
            /// Previous value that was not NaN
            var previousValue = Float.nan
            var previousIndex = 0
            for t in 0..<nTime {
                guard self[l * nTime + t].isNaN else {
                    previousValue = self[l * nTime + t]
                    previousIndex = t
                    continue
                }
                // Seek next valid value
                for t2 in t..<nTime {
                    let value = self[l * nTime + t2]
                    guard !value.isNaN else {
                        continue
                    }
                    // Fill up all values until the first valid value
                    for t in t..<t2 {
                        /// Calculate fraction from 0-1 for linear interpolation
                        let fraction = Float(t - previousIndex) / Float(t2 - previousIndex)
                        let A2 = (abs(previousValue - value) > 180 && value < previousValue) ? value + 360 : value
                        let B2 = (abs(previousValue - value) > 180 && value > previousValue) ? previousValue + 360 : previousValue
                        let h = A2 * fraction + B2 * (1 - fraction)
                        self[l * nTime + t] = h.truncatingRemainder(dividingBy: 360)
                    }
                    break
                }
            }
        }
    }

    /// Interpolate missing values by seeking for the next valid value and perform a hermite interpolation
    mutating func interpolateInplaceHermite(nTime: Int, bounds: ClosedRange<Float>?) {
        precondition(nTime <= self.count)
        precondition(self.count % nTime == 0)
        let nLocations = self.count / nTime
        for l in 0..<nLocations {
            /// At  the boundary, it wont be possible to detect a valid spacing for 4 points
            /// Reuse the previously good known spacing
            var width = 0
            for t in 0..<nTime {
                guard self[l * nTime + t].isNaN else {
                    continue
                }
                var C = Float.nan
                var D = Float.nan
                var posC = 0
                var posD = 0
                // Seek next 2 valid values, point C and D
                for t2 in t..<nTime {
                    let value = self[l * nTime + t2]
                    guard !value.isNaN else {
                        continue
                    }
                    if C.isNaN {
                        C = value
                        posC = t2
                        continue
                    }
                    D = value
                    posD = t2
                    break
                }
                if C.isNaN {
                    // not possible to to any interpolation
                    break
                }
                if D.isNaN {
                    // At the boundary, replicate point C
                    D = C
                    posD = posC
                } else {
                    width = posD - posC
                }
                let posB = Swift.max(posC - width, 0)
                // Replicate point B if A would be outside
                let posA = (posB - width) >= 0 ? posB - width : posB
                let B = self[l * nTime + posB]
                let A = self[l * nTime + posA]
                let a = -A / 2.0 + (3.0 * B) / 2.0 - (3.0 * C) / 2.0 + D / 2.0
                let b = A - (5.0 * B) / 2.0 + 2.0 * C - D / 2.0
                let c = -A / 2.0 + C / 2.0
                let d = B

                // Fill up all missing values until point C
                for t in t..<posC {
                    // fractional position of the missing value in relation to points B and C
                    let f = Float(t - posB) / Float(posC - posB)
                    let interpolated = a * f * f * f + b * f * f + c * f + d
                    self[l * nTime + t] = bounds.map({
                        Swift.min( Swift.max(interpolated, $0.lowerBound), $0.upperBound)
                    }) ?? interpolated
                }
            }
        }
    }

    /// Interpolate missing satellite radiation between two valid observations, e.g. `D--D`.
    /// Each observation covers only its own time step `dt`. Both observations remain unchanged.
    ///
    /// Calculate the clearness index `kt` at both ends of the gap and interpolate it linearly.
    /// Apply the clear-sky factor for each missing step using Haurwitz for shortwave radiation
    /// and Meinel for direct radiation.
    ///
    /// At sunrise or sunset, use the daylight observation's clearness index across the gap.
    /// If neither observation provides a usable index, fill the gap with zero.
    ///
    /// Leave leading and trailing gaps and gaps longer than 12 hours untouched.
    /// If multiple perturbed runs are supplied, dimensions must be [location, member, time].
    mutating func interpolateInplaceSolarSatellite(time: TimerangeDt, grid: any Gridable, locationRange: some RandomAccessCollection<Int>, direct: Bool = false) {
        let nTime = time.count
        let nLocations = locationRange.count
        precondition(nTime > 0 && nLocations > 0 && count % nTime == 0)
        let series = count / nTime
        precondition(series >= nLocations && series % nLocations == 0)
        let nMembers = series / nLocations
        let missingSteps = 12 * 3600 / time.dtSeconds
        guard missingSteps > 0, contains(where: { $0.isNaN }) else { return }

        var firstMissing = nTime
        var lastMissing = 0
        for offset in stride(from: 0, to: count, by: nTime) {
            guard let first = (0..<nTime).first(where: { !self[offset + $0].isNaN }),
                  let last = (first..<nTime).last(where: { !self[offset + $0].isNaN }),
                  let firstGap = (first..<last).first(where: { self[offset + $0].isNaN }),
                  let lastGap = (firstGap..<last).last(where: { self[offset + $0].isNaN }) else { continue }
            firstMissing = Swift.min(firstMissing, firstGap)
            lastMissing = Swift.max(lastMissing, lastGap + 1)
        }
        guard firstMissing < lastMissing else { return }

        // Only the scans immediately before and after a gap are needed.
        let solarHours = (firstMissing - 1)..<(lastMissing + 1)
        let sLow = solarHours.lowerBound
        let sun = ClearSkySolarFactorCache.geometry(time: time, hours: solarHours)
        var cache: ClearSkySolarFactorCache?
        for (location, gridpoint) in locationRange.enumerated() {
            // Reset only for grid points with gaps. All members share the same factors.
            lazy var solar = ClearSkySolarFactorCache.forPoint(gridpoint, grid: grid, sun: sun, direct: direct, reusing: &cache)
            for member in 0..<nMembers {
                let offset = (location * nMembers + member) * nTime
                guard let first = (0..<nTime).first(where: { !self[offset + $0].isNaN }) else { continue }
                var cursor = first + 1
                while let gapStart = (cursor..<nTime).first(where: { self[offset + $0].isNaN }) {
                    guard let gapEnd = (gapStart + 1..<nTime).first(where: { !self[offset + $0].isNaN }) else { break }
                    cursor = gapEnd + 1
                    let gap = gapStart..<gapEnd
                    guard gap.count <= missingSteps else { continue }

                    // Carry the daylight endpoint across sunrise or sunset.
                    let posB = gapStart - 1
                    let posC = gapEnd
                    let width = posC - posB
                    let left = solar.clearness(self[offset + posB], end: posB - sLow, count: 1)
                    let right = solar.clearness(self[offset + posC], end: posC - sLow, count: 1)
                    let start = left.isFinite ? left : right.isFinite ? right : 0
                    let end = right.isFinite ? right : start
                    for step in gap {
                        let fraction = Float(step - posB) / Float(width)
                        let kt = Swift.max(start + (end - start) * fraction, 0)
                        let value = kt * solar.factor(step - sLow)
                        self[offset + step] = kt > Zensun.solarConstant ? Swift.min(value, solar.horizontalLimit(step - sLow)) : value
                    }
                }
            }
        }
    }

    /// Interpolate missing values by seeking for the next valid value and perform a solar backwards interpolation
    /// Calculates the solar position backwards averages over `dt` and estimates the clearness radiation and index `kt`
    /// which is then spline interpolated, but preserves averages
    ///
    /// Assumes that the first value after a series of missing values is the average solar radiation for all missing steps (including self)
    /// Values after missing values will afterwards deaveraged as well
    /// If multiple perturbed runs are supplied, dimensions must be [location, member, time]
    ///
    /// The interpolation can handle mixed missing values e.g. switching from 1 to 3 and then to 6 hourly values
    ///
    /// Automatically detects data spacing. e.g. `--D--D--D` and correctly backfills
    mutating func interpolateInplaceSolarBackwardsAveraged(time: TimerangeDt, grid: any Gridable, locationRange: some RandomAccessCollection<Int>, direct: Bool = false) {
        let nTime = time.count
        let nLocations = locationRange.count
        precondition(nTime > 0 && nLocations > 0 && count % nTime == 0)
        let series = count / nTime
        precondition(series >= nLocations && series % nLocations == 0)
        let nMembers = series / nLocations
        let missingSteps = 12 * 3600 / time.dtSeconds
        guard missingSteps > 0, contains(where: { $0.isNaN }) else { return }

        var firstMissing = nTime
        var lastMissing = 0
        for offset in stride(from: 0, to: count, by: nTime) {
            // Infer the first averaging interval from the first two samples.
            guard let first = (0..<nTime).first(where: { !self[offset + $0].isNaN }),
                  let second = (first + 1..<nTime).first(where: { !self[offset + $0].isNaN }) else { continue }
            let start = Swift.max(first - (second - first - 1), 0)
            guard let last = (start..<nTime).last(where: { !self[offset + $0].isNaN }),
                  let firstGap = (start..<last).first(where: { self[offset + $0].isNaN }),
                  let lastGap = (firstGap..<last).last(where: { self[offset + $0].isNaN }) else { continue }
            firstMissing = Swift.min(firstMissing, firstGap)
            lastMissing = Swift.max(lastMissing, lastGap + 1)
        }
        guard firstMissing < lastMissing else { return }

        // The spline needs one adjacent averaging interval on each side.
        let padding = missingSteps + 1
        let solarHours = Swift.max(0, firstMissing - padding)..<Swift.min(nTime, lastMissing + 1 + padding)
        let sLow = solarHours.lowerBound
        let sun = ClearSkySolarFactorCache.geometry(time: time, hours: solarHours)
        var cache: ClearSkySolarFactorCache?
        for (location, gridpoint) in locationRange.enumerated() {
            // Reset only for grid points with gaps. All members share the same factors.
            lazy var solar = ClearSkySolarFactorCache.forPoint(gridpoint, grid: grid, sun: sun, direct: direct, reusing: &cache)
            for member in 0..<nMembers {
                let offset = (location * nMembers + member) * nTime
                // Infer the first averaging interval from the first two samples.
                guard let first = (0..<nTime).first(where: { !self[offset + $0].isNaN }),
                      let second = (first + 1..<nTime).first(where: { !self[offset + $0].isNaN }) else { continue }
                var cursor = Swift.max(first - (second - first - 1), 0)
                while let gapStart = (cursor..<nTime).first(where: { self[offset + $0].isNaN }) {
                    guard let gapEnd = (gapStart + 1..<nTime).first(where: { !self[offset + $0].isNaN }) else { break }
                    cursor = gapEnd + 1
                    let gap = gapStart..<gapEnd
                    guard gap.count <= missingSteps else { continue }

                    let posB = gapStart - 1
                    let posC = gapEnd
                    let C = self[offset + posC]
                    let width = posC - posB
                    let posA = posB - width
                    let posD = posC + width
                    // Model inputs are assumed to have no isolated zero between positive
                    // daylight averages. Borrow neighbouring clearness at sunrise and sunset.
                    // An isolated zero would gain energy because means <= 5 W/m² are not rescaled.
                    let ktC = C > 0 ? solar.clearness(C, end: posC - sLow, count: width) : .nan
                    let ktB: Float
                    // The preceding interval is (posA, posB]. Its first cached factor
                    // is posA + 1, so the boundary sample itself may precede the cache.
                    if posA >= 0 && posA + 1 >= sLow && self[offset + posA].isFinite {
                        let value = self[offset + posA + 1 ..< offset + posB + 1].mean()
                        ktB = solar.clearness(value, end: posB - sLow, count: width)
                    } else {
                        ktB = .nan
                    }
                    let ktD = posD < solarHours.upperBound && self[offset + posD].isFinite
                        ? solar.clearness(self[offset + posD], end: posD - sLow, count: width) : Float.nan

                    if ktB.isNaN, ktC.isNaN, ktD.isNaN {
                        // night time. Does not apply +1 to range, because current value should already be 0
                        for t in gap {
                            self[offset + t] = 0
                        }
                        continue
                    }
                    let spline = Zensun.SolarIntegral.clearnessSpline(previous: ktB, current: ktC, next: ktD)
                    let range = gap.lowerBound...posC
                    var sum: Float = 0
                    for step in range {
                        let fraction = Float(step - posB) / Float(width)
                        let kt = Zensun.SolarIntegral.splineInterpolateCentered(spline, fraction: fraction)
                        let value = Swift.max(kt, 0) * solar.factor(step - sLow)
                        self[offset + step] = value
                        sum += value
                    }
                    // Preserve the original mean only for model averages above 5 W/m².
                    let preserveMean = C > 5
                    let scale = preserveMean ? (sum <= 5 ? 0 : C / sum * Float(width)) : 1
                    // The Bézier curve cannot exceed its largest control point.
                    let peak = Swift.max(spline.start, spline.control, spline.end)
                    if peak * scale <= Zensun.solarConstant {
                        if preserveMean {
                            for step in range { self[offset + step] *= scale }
                        }
                        continue
                    }

                    var excess: Float = 0
                    var spare: Float = 0
                    for step in range {
                        let value = self[offset + step] * scale
                        let limit = solar.horizontalLimit(step - sLow)
                        self[offset + step] = Swift.min(value, limit)
                        excess += Swift.max(value - limit, 0)
                        spare += Swift.max(limit - value, 0)
                    }
                    // Redistribute clipped energy in proportion to the remaining capacity.
                    if preserveMean && excess > 0 && spare > 0 {
                        let fraction = Swift.min(excess / spare, 1)
                        for step in range {
                            let limit = solar.horizontalLimit(step - sLow)
                            self[offset + step] += (limit - self[offset + step]) * fraction
                        }
                    }
                }
            }
        }
    }
}

/// Lazy clear-sky calculations used by solar interpolation.
/// Reference semantics keep the factor buffer unique when accessed through a lazy local variable.
private final class ClearSkySolarFactorCache {
    typealias Sun = Zensun.SolarIntegral.ClearSkyStep
    private let sun: [Sun]
    private var location: Zensun.SolarIntegral.Location
    private let direct: Bool
    private var cache: [Float]

    /// Time-dependent geometry is shared by every location and ensemble member.
    static func geometry(time: TimerangeDt, hours: Range<Int>) -> [Sun] {
        hours.map { index in
            let timestamp = time.range.lowerBound.add(index * time.dtSeconds)
            return Sun(timestamp, dtSeconds: time.dtSeconds)
        }
    }

    static func forPoint(
        _ gridpoint: Int, grid: any Gridable, sun: [Sun], direct: Bool,
        reusing previous: inout ClearSkySolarFactorCache?
    ) -> ClearSkySolarFactorCache {
        let (lat, lon) = grid.getCoordinates(gridpoint: gridpoint)
        let location = Zensun.SolarIntegral.Location(latitude: lat, longitude: lon)
        if let previous {
            previous.location = location
            previous.cache.withUnsafeMutableBufferPointer { $0.update(repeating: .nan) }
            return previous
        }
        let result = ClearSkySolarFactorCache(sun: sun, location: location, direct: direct)
        previous = result
        return result
    }

    private init(sun: [Sun], location: Zensun.SolarIntegral.Location, direct: Bool) {
        self.direct = direct
        self.sun = sun
        self.location = location
        self.cache = [Float](repeating: .nan, count: sun.count)
    }

    // Normalize the daylight integral by the full step, including any darkness.
    func factor(_ index: Int) -> Float {
        if !cache[index].isNaN { return cache[index] }
        let value = sun[index].factor(at: location, direct: direct)
        cache[index] = value
        return value
    }

    func horizontalLimit(_ index: Int) -> Float {
        let geometry = sun[index]
        return Zensun.SolarIntegral(location: location, step: geometry.step).horizontalLimit(denominator: geometry.denominator)
    }

    func clearness(_ value: Float, end: Int, count: Int) -> Float {
        var sum: Float = 0
        for index in (end + 1 - count)...end { sum += factor(index) }
        return Zensun.SolarIntegral.clearnessIndex(value, factor: sum / Float(count))
    }
}
