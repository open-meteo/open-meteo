import Foundation

extension Array where Element == Float {
    /// bounds: Apply min and max after interpolation
    func interpolate(type: ReaderInterpolation, timeOld: TimerangeDt, timeNew: TimerangeDt, latitude: Float, longitude: Float, scalefactor: Float) -> [Float] {
        switch type {
        case .linear:
            return interpolateLinear(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor)
        case .linearDegrees:
            return interpolateLinearDegrees(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor)
        case .hermite(let bounds):
            return interpolateHermite(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor, bounds: bounds)
        case .solar_backwards_averaged, .solar_backwards_missing_not_averaged:
            return interpolateSolarBackwards(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude, direct: false)
        case .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged:
            return interpolateSolarBackwards(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude, direct: true)
        case .backwards_sum:
            return backwardsSum(timeOld: timeOld, timeNew: timeNew)
        case .backwards, .backwards_max:
            return backwards(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor)
        }
    }

    /// Interpolate clearness relative to Meinel for direct radiation and Haurwitz otherwise.
    /// Normalize over the complete source interval even for a partial output request.
    /// Keep fractional watts so aggregating the shorter steps recovers the input mean.
    private func interpolateSolarBackwards(timeOld: TimerangeDt, timeNew: TimerangeDt, latitude: Float, longitude: Float, direct: Bool) -> [Float] {
        guard timeNew.count > 0 else { return [] }
        let location = Zensun.SolarIntegral.Location(latitude: latitude, longitude: longitude)
        let dt = timeNew.dtSeconds
        let sourceDt = timeOld.dtSeconds

        // Integrate each full source interval using its endpoint solar geometry, even
        // for partial requests. In-place interpolation averages finer-step integrals,
        // so the clearness indices can differ slightly near sunrise and sunset.
        let clearness = zip(self, timeOld).map { mean, timestamp -> Float in
            guard mean.isFinite else { return .nan }
            let step = Zensun.SolarIntegral.Step(timestamp, dtSeconds: sourceDt)
            let radius = timestamp.getSunRadius()
            let solar = Zensun.SolarIntegral(location: location, step: step)
            let factor = solar.clearSkyIntegral(direct: direct) / (radius * radius * step.width)
            return Zensun.SolarIntegral.solarClearnessIndex(mean: mean, factor: factor)
        }

        let start = timeNew.range.lowerBound.timeIntervalSince1970 - dt
        let end = start + timeNew.count * dt
        var output = [Float](repeating: 0, count: timeNew.count)
        var weights = [Float]()
        weights.reserveCapacity(sourceDt / dt + 2)
        for (i, (mean, timestamp)) in zip(self, timeOld).enumerated() {
            let hi = timestamp.timeIntervalSince1970
            let lo = hi - sourceDt
            guard hi > start, lo < end else { continue }

            // Split at output boundaries, including intervals straddling two input steps.
            let offset = (lo - start).moduloPositive(dt)
            let first = (lo - start - offset) / dt
            if mean.isNaN {
                let last = (hi - 1 - start) / dt
                for i in Swift.max(first, 0)...Swift.min(last, output.count - 1) {
                    output[i] = .nan
                }
                continue
            }
            guard mean > 0 else { continue }
            let current = clearness[i]
            let spline = Zensun.SolarIntegral.useClearnessSpline(mean: mean, index: current)
                ? Zensun.SolarIntegral.clearnessSpline(
                    previous: i > 0 ? clearness[i - 1] : .nan,
                    current: current,
                    next: i + 1 < clearness.count ? clearness[i + 1] : .nan
                ) : nil
            var lower = lo
            var upper = Swift.min(lo + dt - offset, hi)
            var sum: Float = 0
            weights.removeAll(keepingCapacity: true)
            while lower < hi {
                let endTime = Timestamp(upper)
                let step = Zensun.SolarIntegral.Step(endTime, dtSeconds: upper - lower)
                let solar = Zensun.SolarIntegral(location: location, step: step)
                let fraction = Float((lower - lo) + (upper - lo)) / (2 * Float(sourceDt))
                let kt: Float
                if let spline {
                    kt = Zensun.SolarIntegral.splineInterpolateCentered(spline, fraction: fraction)
                } else {
                    kt = 1
                }
                let radius = endTime.getSunRadius()
                let weight = kt * solar.clearSkyIntegral(direct: direct) / (radius * radius)
                weights.append(weight)
                sum += weight
                lower = upper
                upper = Swift.min(upper + dt, hi)
            }
            guard sum > 0 else { continue }
            let scale = mean * Float(sourceDt) / Float(dt)
            for (index, weight) in weights.enumerated() where output.indices.contains(first + index) {
                output[first + index] += (weight / sum) * scale
            }
        }
        return output
    }

    /// Spread each accumulation over the shorter steps preceding and ending at its timestamp.
    /// Keep fractional amounts so summing the steps recovers the original total and
    /// subtracting snowfall from precipitation does not turn rounding differences into rain.
    func backwardsSum(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt) -> [Float] {
        let multiply = Float(time.dtSeconds) / Float(timeLow.dtSeconds)
        return time.map { t in
            /// Take the next array element, except it it is the same timestamp
            let index = Swift.min((t.timeIntervalSince1970 - time.dtSeconds) / timeLow.dtSeconds + 1 - timeLow.range.lowerBound.timeIntervalSince1970 / timeLow.dtSeconds, self.count - 1)
            return self[index] * multiply
        }
    }

    func backwards(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, scalefactor: Float) -> [Float] {
        return time.map { t in
            /// Take the next array element, except it it is the same timestamp
            let index = Swift.min((t.timeIntervalSince1970 - time.dtSeconds) / timeLow.dtSeconds + 1 - timeLow.range.lowerBound.timeIntervalSince1970 / timeLow.dtSeconds, self.count - 1)
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            return roundf(self[index] * scalefactor) / scalefactor
        }
    }

    /// Interpolate degree values from 0-360°
    func interpolateLinearDegrees(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, scalefactor: Float) -> [Float] {
        return time.map { t in
            let index = t.timeIntervalSince1970 / timeLow.dtSeconds - timeLow.range.lowerBound.timeIntervalSince1970 / timeLow.dtSeconds
            let fraction = Float(t.timeIntervalSince1970 % timeLow.dtSeconds) / Float(timeLow.dtSeconds)
            let A = self[index]
            let B = index + 1 >= self.count ? A : self[index + 1]
            let A2 = (abs(B - A) > 180 && A < B) ? A + 360 : A
            let B2 = (abs(B - A) > 180 && A > B) ? B + 360 : B
            let h = A2 * (1 - fraction) + B2 * fraction
            let h2 = h.truncatingRemainder(dividingBy: 360)
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            return roundf(h2 * scalefactor) / scalefactor
        }
    }

    func interpolateLinear(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, scalefactor: Float) -> [Float] {
        return time.map { t in
            let index = t.timeIntervalSince1970 / timeLow.dtSeconds - timeLow.range.lowerBound.timeIntervalSince1970 / timeLow.dtSeconds
            let fraction = Float(t.timeIntervalSince1970 % timeLow.dtSeconds) / Float(timeLow.dtSeconds)
            let A = self[index]
            let B = index + 1 >= self.count ? A : self[index + 1]
            let h = A * (1 - fraction) + B * fraction
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            return roundf(h * scalefactor) / scalefactor
        }
    }

    func interpolateHermite(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, scalefactor: Float, bounds: ClosedRange<Float>?) -> [Float] {
        return time.map { t in
            let index = t.timeIntervalSince1970 / timeLow.dtSeconds - timeLow.range.lowerBound.timeIntervalSince1970 / timeLow.dtSeconds
            let fraction = Float(t.timeIntervalSince1970 % timeLow.dtSeconds) / Float(timeLow.dtSeconds)

            let B = self[index]
            let A = index - 1 < 0 ? B : self[index - 1].isNaN ? B : self[index - 1]
            let C = index + 1 >= self.count ? B : self[index + 1].isNaN ? B : self[index + 1]
            let D = index + 2 >= self.count ? C : self[index + 2].isNaN ? B : self[index + 2]
            let a = -A / 2.0 + (3.0 * B) / 2.0 - (3.0 * C) / 2.0 + D / 2.0
            let b = A - (5.0 * B) / 2.0 + 2.0 * C - D / 2.0
            let c = -A / 2.0 + C / 2.0
            let d = B
            let h = a * fraction * fraction * fraction + b * fraction * fraction + c * fraction + d
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            let hScaled = roundf(h * scalefactor) / scalefactor
            if let bounds = bounds {
                return Swift.min(Swift.max(hScaled, bounds.lowerBound), bounds.upperBound)
            }
            return hScaled
        }
    }
}
