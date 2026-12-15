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
            interpolateInplaceSolarBackwards(time: time, grid: grid, locationRange: locationRange, missingValuesAreBackwardsAveraged: true)
        case .solar_backwards_missing_not_averaged:
            interpolateInplaceSolarBackwards(time: time, grid: grid, locationRange: locationRange, missingValuesAreBackwardsAveraged: false)
        case .solar_direct_backwards_averaged:
            interpolateInplaceSolarBackwards(time: time, grid: grid, locationRange: locationRange, missingValuesAreBackwardsAveraged: true, direct: true)
        case .solar_direct_backwards_missing_not_averaged:
            interpolateInplaceSolarBackwards(time: time, grid: grid, locationRange: locationRange, missingValuesAreBackwardsAveraged: false, direct: true)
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

    /// Interpolate missing values by seeking for the next valid value and perform a solar backwards interpolation
    /// Calculates the solar position backwards averages over `dt` and estimates the clearness radiation and index `kt`
    /// which is then spline interpolated, but preserves averages
    ///
    /// Assumes that the first value after a series of missing values is the average solar radiation for all missing steps (including self)
    /// Values after missing values will afterwards deaveraged as well (except if missingValuesAreBackwardsAveraged=false)
    /// If multiple perturbed runs are supplied, dimensions must be [location, member, time]
    ///
    /// The interpolation can handle mixed missing values e.g. switching from 1 to 3 and then to 6 hourly values
    ///
    /// Automatically detects data spacing. e.g. `--D--D--D` and correctly backfills
    ///
    /// If `missingValuesAreBackwardsAveraged` is set, it is assumed that values after missing data is properly averaged over the missing time-steps.
    /// `true` for weather model data. `false` for satellite data and other measurements
    mutating func interpolateInplaceSolarBackwards(time: TimerangeDt, grid: any Gridable, locationRange: some RandomAccessCollection<Int>, missingValuesAreBackwardsAveraged: Bool, direct: Bool = false) {
        let nTime = time.count
        precondition(nTime <= self.count)
        precondition(self.count % nTime == 0)

        /// May contain multiple members
        let nTimeSeries = self.count / nTime
        let nLocations = locationRange.count
        let nMembers = nTimeSeries / nLocations
        precondition(nLocations <= nTimeSeries)
        precondition(nTimeSeries % nLocations == 0)
        
        // If no values are missing, return and do not calculate solar coefficients
        guard self.contains(where: { $0.isNaN }) else {
            return
        }
        
        // Find first and last missing values, but start from the first valid value
        // Checks all time series
        var firstMissing = nTime
        var lastMissing = 0
        for l in 0..<nTimeSeries {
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
            // Trailing NaNs have no right endpoint and cannot be interpolated.
            let lastValid = (firstValid..<nTime).last(where: { !self[l * nTime + $0].isNaN }) ?? firstValid
            for i in firstValid..<lastValid {
                guard self[l * nTime + i].isNaN else {
                    continue
                }
                if i < firstMissing {
                    firstMissing = i
                }
                if i > lastMissing {
                    lastMissing = i
                }
            }
        }
        // Only first timestep is missing -> nothing to do here.
        guard firstMissing <= lastMissing else {
            return
        }
        
        let maximumMissingHours = 12
        let missingSteps = maximumMissingHours * 3600 / time.dtSeconds
        guard missingSteps > 0 else { return }
        
        // The longest source interval includes the missing steps and its endpoint.
        // Include one neighbouring interval on each side.
        let padding = missingSteps + 1
        let solarHours = Swift.max(0, firstMissing - padding) ..< Swift.min(nTime, lastMissing + 2 + padding)
        /// Only calculate solar coefficients for this time-range
        let solarTime = TimerangeDt(
            start: time.range.lowerBound.add(solarHours.lowerBound * time.dtSeconds),
            nTime: solarHours.count,
            dtSeconds: time.dtSeconds
        )

        // Time-dependent geometry is shared by every location. Compute it once.
        let sun = solarTime.map { timestamp in
            let step = Zensun.SolarIntegral.Step(timestamp, dtSeconds: time.dtSeconds)
            let rsun = timestamp.getSunRadius()
            return (step: step, denominator: rsun * rsun * step.width)
        }
        let sLow = solarHours.lowerBound
        for (location, gridpoint) in locationRange.enumerated() {
            // Skip empty/complete series and trailing gaps before projecting this
            // location or allocating its solar cache. Check all ensemble members.
            let needsInterpolation = (0..<nMembers).contains { member in
                let offset = (location * nMembers + member) * nTime
                guard let first = (0..<nTime).first(where: { !self[offset + $0].isNaN }),
                      let second = (first + 1..<nTime).first(where: { !self[offset + $0].isNaN }),
                      let last = (second..<nTime).last(where: { !self[offset + $0].isNaN }) else { return false }
                // Preserve the backwards-average leading-gap adjustment.
                let start = Swift.max(first - (second - first - 1), 0)
                return (start..<last).contains { self[offset + $0].isNaN }
            }
            guard needsInterpolation else { continue }
            let (lat, lon) = grid.getCoordinates(gridpoint: gridpoint)
            // Each location owns its lazy cache, shared across its ensemble members.
            var solar = ClearSkySolarFactorCache(sun: sun, latitude: lat, longitude: lon, direct: direct)

            for member in 0..<nMembers {
                let l = location * nMembers + member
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

                var cursor = firstValid
                while cursor < nTime {
                    let t = cursor
                    cursor += 1
                    guard self[l * nTime + t].isNaN else { continue }

                    // Scan each gap once. Leave long outages untouched and resume
                    // after their right endpoint so later short gaps can be filled.
                    while cursor < nTime && self[l * nTime + cursor].isNaN {
                        cursor += 1
                    }
                    guard cursor < nTime else { break }
                    let posC = cursor
                    cursor += 1
                    guard posC - t <= missingSteps else { continue }
                    let posB = t - 1
                    let C = self[l * nTime + posC]
                    let width = posC - posB
                    let posA = posB - width
                    let posD = posC + width
                    let offset = l * nTime
                    let samples = missingValuesAreBackwardsAveraged ? width : 1
                    // Model inputs are assumed to have no isolated zero between positive
                    // daylight averages. Borrow neighbouring clearness at sunrise and sunset.
                    // An isolated zero would gain energy because means <= 5 W/m² are not rescaled.
                    let ktC = C > 0 ? solar.clearness(C, end: posC - sLow, count: samples) : .nan
                    let ktB: Float
                    if posA >= sLow && self[offset + posA].isFinite {
                        let value = missingValuesAreBackwardsAveraged ? self[offset + posA + 1 ..< offset + posB + 1].mean() : self[offset + posB]
                        ktB = solar.clearness(value, end: posB - sLow, count: samples)
                    } else {
                        ktB = .nan
                    }
                    let ktD = posD < solarHours.upperBound && self[offset + posD].isFinite
                        ? solar.clearness(self[offset + posD], end: posD - sLow, count: samples) : Float.nan

                    if ktB.isNaN, ktC.isNaN, ktD.isNaN {
                        // night time. Does not apply +1 to range, because current value should already be 0
                        for t in t..<posC {
                            self[l * nTime + t] = 0
                        }
                        continue
                    }
                    let spline = Zensun.SolarIntegral.clearnessSpline(previous: ktB, current: ktC, next: ktD)
                    let range = t..<(missingValuesAreBackwardsAveraged ? posC + 1 : posC)
                    var sum: Float = 0
                    for step in range {
                        let fraction = Float(step - posB) / Float(width)
                        let kt = Zensun.SolarIntegral.splineInterpolateCentered(spline, fraction: fraction)
                        let value = Swift.max(kt, 0) * solar.factor(step - sLow)
                        self[l * nTime + step] = value
                        sum += value
                    }
                    // Preserve the original mean only for model averages above 5 W/m².
                    let preserveMean = missingValuesAreBackwardsAveraged && C > 5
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
                    // Redistribute clipped energy in proportion to the remaining
                    // capacity. Satellite gaps have no prescribed interval mean.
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
private struct ClearSkySolarFactorCache {
    typealias Sun = (step: Zensun.SolarIntegral.Step, denominator: Float)
    private let sun: [Sun]
    private let location: Zensun.SolarIntegral.Location
    private let direct: Bool
    private var cache: [Float]

    init(sun: [Sun], latitude: Float, longitude: Float, direct: Bool) {
        self.direct = direct
        self.sun = sun
        self.location = Zensun.SolarIntegral.Location(latitude: latitude, longitude: longitude)
        self.cache = [Float](repeating: .nan, count: sun.count)
    }

    // Normalize the daylight integral by the full step, including any darkness.
    mutating func factor(_ index: Int) -> Float {
        if !cache[index].isNaN { return cache[index] }
        let geometry = sun[index]
        let solar = Zensun.SolarIntegral(location: location, step: geometry.step)
        let value = solar.clearSkyIntegral(direct: direct) / geometry.denominator
        cache[index] = value
        return value
    }

    func horizontalLimit(_ index: Int) -> Float {
        let geometry = sun[index]
        return Zensun.SolarIntegral(location: location, step: geometry.step).horizontalLimit(denominator: geometry.denominator)
    }

    mutating func clearness(_ value: Float, end: Int, count: Int) -> Float {
        var sum: Float = 0
        for index in (end + 1 - count)...end { sum += factor(index) }
        return Zensun.SolarIntegral.clearnessIndex(value, factor: sum / Float(count))
    }
}
