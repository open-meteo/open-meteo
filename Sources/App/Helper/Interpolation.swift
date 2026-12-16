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
            return interpolateSolarBackwards(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude, scalefactor: scalefactor, direct: false)
        case .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged:
            return interpolateSolarBackwards(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude, scalefactor: scalefactor, direct: true)
        case .backwards_sum:
            return backwardsSum(timeOld: timeOld, timeNew: timeNew)
        case .backwards, .backwards_max:
            return backwards(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor)
        }
    }

    func interpolateSolarBackwards(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, latitude: Float, longitude: Float, scalefactor: Float, direct: Bool) -> [Float] {
        // Interpolate the clearness index at the midpoints of the averaging intervals.
        let location = Zensun.SolarIntegral.Location(latitude: latitude, longitude: longitude)
        let dt = time.dtSeconds
        let dtOld = timeLow.dtSeconds
        let tStart = timeLow.range.lowerBound.timeIntervalSince1970

        let sourceCount = Swift.min(count, timeLow.count)
        let lastOffset = (sourceCount - 1) * dtOld
        let midpointShift = dtOld / 2 - dt / 2
        var nextSource = 0
        var cachedA = Float.nan, cachedB = Float.nan, cachedC = Float.nan, cachedD = Float.nan
        return time.map { t in
            // The first source interval starts one full step before its timestamp.
            // Inside the outer half-intervals, hold the nearest clearness index
            // constant while the target solar factor continues to change.
            let offset = t.timeIntervalSince1970 - tStart
            guard offset >= dt - dtOld, offset <= lastOffset else { return .nan }
            let midpoint = Swift.min(Swift.max(offset + midpointShift, 0), lastOffset)
            let (indexB, fraction) = midpoint.moduloFraction(dtOld)
            let indexC = Swift.min(indexB + 1, sourceCount - 1)

            // A missing neighbour only invalidates output intervals that overlap it.
            let boundary = indexB * dtOld
            if (self[indexB].isNaN && offset - dt < boundary)
                || (self[indexC].isNaN && offset > boundary) {
                return .nan
            }
            let target = Zensun.SolarIntegral.ClearSkyStep(t, dtSeconds: dt)
            let geometry = Zensun.SolarIntegral(location: location, step: target.step)
            let solar = geometry.clearSkyIntegral(direct: direct) / target.denominator
            guard solar > 0 else { return 0 }

            // Roll the four Hermite samples forward, skipping unused intervals after night.
            // Keep D at the last source value when the window extends past the series.
            nextSource = Swift.max(nextSource, indexB - 1)
            while nextSource <= indexB + 2 {
                cachedA = cachedB
                cachedB = cachedC
                cachedC = cachedD
                if nextSource < sourceCount {
                    let timestamp = timeLow.range.lowerBound.add(nextSource * dtOld)
                    let factor = Zensun.SolarIntegral.ClearSkyStep(timestamp, dtSeconds: dtOld).factor(at: location, direct: direct)
                    cachedD = Zensun.SolarIntegral.clearnessIndex(self[nextSource], factor: factor)
                }
                nextSource += 1
            }

            // Fill missing neighbours only in the current window.
            var ktA = indexB == 0 ? cachedB : cachedA
            var ktB = cachedB
            var ktC = cachedC
            var ktD = cachedD
            // In deep winter even noon can be too dim to normalize any of the four
            // samples. Keep the overlapping source means without dividing by a tiny profile.
            if ktA.isNaN, ktB.isNaN, ktC.isNaN, ktD.isNaN {
                let mean: Float
                if offset <= boundary {
                    mean = self[indexB]
                } else if offset - dt >= boundary {
                    mean = self[indexC]
                } else {
                    let fraction = Float(offset - boundary) / Float(dt)
                    mean = self[indexB] * (1 - fraction) + self[indexC] * fraction
                }
                guard mean > 0 else { return 0 }
                let limit = geometry.horizontalLimit(denominator: target.denominator)
                return roundf(Swift.min(mean, limit) * scalefactor) / scalefactor
            }
            if ktA.isNaN {
                ktA = !ktB.isNaN ? ktB : !ktC.isNaN ? ktC : ktD
            }
            if ktB.isNaN {
                ktB = !ktA.isNaN ? ktA : !ktC.isNaN ? ktC : ktD
            }
            if ktC.isNaN {
                ktC = !ktB.isNaN ? ktB : !ktD.isNaN ? ktD : ktA
            }
            if ktD.isNaN {
                ktD = !ktC.isNaN ? ktC : !ktB.isNaN ? ktB : ktA
            }

            // A sharp cloud transition outside this interval can pull the cubic
            // beyond either endpoint. Bound clearness before applying solar geometry.
            let cubic = Interpolations.hermite(A: ktA, B: ktB, C: ktC, D: ktD, fraction: fraction)
            let kt = Swift.min(Swift.max(cubic, Swift.min(ktB, ktC)), Swift.max(ktB, ktC))
            var radiation = kt * solar
            // Both clear-sky profiles are bounded by the geometric projection.
            if kt > Zensun.solarConstant {
                radiation = Swift.min(radiation, geometry.horizontalLimit(denominator: target.denominator))
            }
            return roundf(radiation * scalefactor) / scalefactor
        }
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
            let B = fraction == 0 || index + 1 >= self.count ? A : self[index + 1]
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
            let B = fraction == 0 || index + 1 >= self.count ? A : self[index + 1]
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
            // Only the outer slope samples may be missing between two source times.
            let C = index + 1 < count ? self[index + 1] : .nan
            if fraction != 0 && C.isNaN { return .nan }
            let A = index - 1 < 0 ? B : self[index - 1].isNaN ? B : self[index - 1]
            let D = index + 2 >= self.count ? C : self[index + 2].isNaN ? B : self[index + 2]
            let h = Interpolations.hermite(A: A, B: B, C: C, D: D, fraction: fraction)
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            let hScaled = roundf(h * scalefactor) / scalefactor
            if let bounds = bounds {
                return Swift.min(Swift.max(hScaled, bounds.lowerBound), bounds.upperBound)
            }
            return hScaled
        }
    }
}
