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
            return interpolateSolarBackwards(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude, scalefactor: scalefactor)
        case .solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged:
            return interpolateDirectRadiation(timeOld: timeOld, timeNew: timeNew, latitude: latitude, longitude: longitude)
        case .backwards_sum:
            return backwardsSum(timeOld: timeOld, timeNew: timeNew)
        case .backwards, .backwards_max:
            return backwards(timeOld: timeOld, timeNew: timeNew, scalefactor: scalefactor)
        }
    }

    /// Distribute each direct horizontal mean according to its sunlit Meinel profile.
    /// Normalize over the complete source interval even for a partial output request.
    /// Keep fractional watts so aggregating the shorter steps recovers the input mean.
    private func interpolateDirectRadiation(timeOld: TimerangeDt, timeNew: TimerangeDt, latitude: Float, longitude: Float) -> [Float] {
        let location = Zensun.SolarIntegral.Location(latitude: latitude, longitude: longitude)
        let dt = timeNew.dtSeconds
        let sourceDt = timeOld.dtSeconds
        let start = timeNew.range.lowerBound.timeIntervalSince1970 - dt
        guard timeNew.count > 0 else { return [] }
        let end = start + timeNew.count * dt
        var output = [Float](repeating: 0, count: timeNew.count)
        var weights = [Float]()
        weights.reserveCapacity(sourceDt / dt + 2)
        for (mean, timestamp) in zip(self, timeOld) {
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
            var lower = lo
            var upper = Swift.min(lo + dt - offset, hi)
            var sum: Float = 0
            weights.removeAll(keepingCapacity: true)
            while lower < hi {
                let step = Zensun.SolarIntegral.Step(Timestamp(upper), dtSeconds: upper - lower)
                let weight = Zensun.SolarIntegral(location: location, step: step).directClearSky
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

    func interpolateSolarBackwards(timeOld timeLow: TimerangeDt, timeNew time: TimerangeDt, latitude: Float, longitude: Float, scalefactor: Float) -> [Float] {
        /// Like regular hermite, but interpolated via clearsky index kt derived with solar factor
        let position = RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1)
        let solarLow = Zensun.calculateRadiationBackwardsAveraged(grid: position, locationRange: 0..<1, timerange: timeLow).data
        let solar = Zensun.calculateRadiationBackwardsAveraged(grid: position, locationRange: 0..<1, timerange: time).data

        let dt = time.dtSeconds
        let dtOld = timeLow.dtSeconds
        let tStart = timeLow.range.lowerBound.timeIntervalSince1970
        
        /// Make sure solar radiation does not exceed 95% extraterrestrial radiation.
        let radLimit = Zensun.solarConstant * 0.95

        /// At low solar inclination angles (less than 5 watts), reuse clearness factors from other timesteps
        let radMinium = 5 / Zensun.solarConstant

        return time.enumerated().map { i, t in
            // time need to be shifted by dtOld/2 because those are averages over time
            let (index, fraction) = (t.timeIntervalSince1970 - tStart + dtOld - dt - dtOld / 2 + dt / 2).moduloFraction(dtOld)
            if index < 0 {
                return .nan
            }

            let indexB = Swift.max(index, 0)
            let indexA = Swift.max(index - 1, 0)
            let indexC = Swift.min(index + 1, self.count - 1)
            let indexD = Swift.min(index + 2, self.count - 1)

            if self[indexB].isNaN {
                return .nan
            }
            if solar[i] == 0 {
                return 0 // Night
            }

            let A = self[indexA]
            let B = self[indexB]
            let C = self[indexC]
            let D = self[indexD]

            let solA = solarLow[indexA]
            let solB = solarLow[indexB]
            let solC = solarLow[indexC]
            let solD = solarLow[indexD]

            var ktA = solA <= radMinium ? .nan : Swift.min(A / solA, radLimit)
            var ktB = solB <= radMinium ? .nan : Swift.min(B / solB, radLimit)
            var ktC = solC <= radMinium ? .nan : Swift.min(C / solC, radLimit)
            var ktD = solD <= radMinium ? .nan : Swift.min(D / solD, radLimit)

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

            // no interpolation
            // return (fraction < 0.5 ? ktB : ktC) * solar[i]

            // linear interpolation
            // return (ktB * (1-fraction) + ktC * fraction) * solar[i]

            let a = -ktA / 2.0 + (3.0 * ktB) / 2.0 - (3.0 * ktC) / 2.0 + ktD / 2.0
            let b = ktA - (5.0 * ktB) / 2.0 + 2.0 * ktC - ktD / 2.0
            let c = -ktA / 2.0 + ktC / 2.0
            let d = ktB
            let h = (a * fraction * fraction * fraction + b * fraction * fraction + c * fraction + d) * solar[i]
            if h < 0 && B >= 0 && C >= 0 {
                /// Derivatives may trigger negative radiation, if values drop to fast. Fallback to linear interpolation
                let linear = (ktB * (1 - fraction) + ktC * fraction) * solar[i]
                return roundf(linear * scalefactor) / scalefactor
            }
            /// adjust it to scalefactor, otherwise interpolated values show more level of detail
            return roundf(h * scalefactor) / scalefactor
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
