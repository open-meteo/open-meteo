import Foundation

extension Zensun {
    /// Calculate DNI based on zenith angle
    public static func calculateInstantDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let site = SolarSite(latitude: latitude, longitude: longitude)
        return zip(directRadiation, timerange).map { horizontal, timestamp in
            guard horizontal > 0 else { return horizontal.isNaN ? .nan : 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: 0)
            return Float(sun.instantDNI(Double(horizontal)))
        }
    }

    /// Reference mean DNI using one-minute samples for hourly inputs by default.
    /// Sample each Meinel subinterval at its midpoint to avoid an endpoint time shift.
    public static func calculateBackwardsDNISupersampled(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, samples: Int = 60) -> [Float] {
        precondition(samples > 0 && timerange.dtSeconds.isMultiple(of: samples), "Samples must split the interval into whole seconds")
        let dt = timerange.dtSeconds / samples
        let fine = TimerangeDt(start: timerange.range.lowerBound.add(dt - timerange.dtSeconds), nTime: timerange.count * samples, dtSeconds: dt)
        let horizontal = directRadiation.interpolateSolarBackwards(timeOld: timerange, timeNew: fine, latitude: latitude, longitude: longitude, scalefactor: 1000, direct: true)
        let radians = Double.pi / 180
        let width = Double(dt) * radians / 240
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let dni = zip(horizontal, fine).map { mean, timestamp -> Float in
            if mean.isNaN { return .nan }
            guard mean > 0 else { return 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let mu = sun.cosZenith(at: sun.end - width / 2)
            guard mu > 0 else { return 0 }
            let profile = sun.meanProfile(direct: true)
            guard profile > 0 else { return 0 }
            let beam = min(Double(mean) * meinelTransmission(mu) / profile, sun.extraterrestrialDNI)
            return Float(sun.limitedDNI(beam, at: mu))
        }
        return dni.mean(by: samples)
    }

    /// Convert a mean direct horizontal irradiance over the preceding interval to DNI.
    public static func calculateBackwardsDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, convertToInstant: Bool = false) -> [Float] {
        if convertToInstant {
            return calculateInstantRadiation(directRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: .dni)
        }
        // Normalize the constant daylight beam to the horizontal mean before
        // applying the Meinel bound at each sample.
        let radians = Double.pi / 180
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * radians / 240

        return zip(directRadiation, timerange).map { horizontal, timestamp in
            if horizontal.isNaN { return .nan }
            guard horizontal > 0 else { return 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.daylightProjection.integral
            guard projection > 0 else { return 0 }
            let beam = sun.daylightDNI(horizontal, projection: projection)
            guard sun.minimumCosZenith < dniLimitEnd else { return Float(beam) }
            var energy = 0.0
            for (angle, weight) in sun.daylightSamples(beam: beam) {
                energy += weight * sun.limitedDNI(beam, at: sun.cosZenith(at: angle))
            }
            return Float(energy / width)
        }
    }

    /// With only a horizontal standard deviation available, assume a constant
    /// beam during daylight. Both means include darkness, so the interval width
    /// cancels. A nonlinear clear-sky cap would require individual members.
    static func calculateBackwardsDNISpread(directSpread: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * (.pi / 180) / 240
        return zip(directSpread, timerange).map { spread, timestamp in
            guard spread > 0 else { return spread.isNaN ? .nan : 0 }
            let projection = SolarBeamInterval(timestamp: timestamp, site: site, width: width).daylightProjection
            guard projection.integral > 0 else { return 0 }
            return Float(Double(spread) * projection.sunlitWidth / projection.integral)
        }
    }

    enum InstantRadiationOutput {
        case direct, diffuse, dni, shortwave
    }

    /// Walk backwards so the direct and shortwave profiles share one solar position
    /// per timestamp. Only the next clearness index for each profile is needed.
    static func calculateInstantRadiation(_ means: [Float], shortwave: [Float]? = nil, latitude: Float, longitude: Float, timerange: TimerangeDt, output: InstantRadiationOutput) -> [Float] {
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * (.pi / 180) / 240
        let count = min(timerange.count, means.count, shortwave?.count ?? means.count)
        var result = [Float](repeating: 0, count: count)
        var next: ClearnessSample?
        var nextShortwave: ClearnessSample?
        let available = max(means.count, shortwave?.count ?? 0)
        for i in (0..<min(count + 1, available)).reversed() {
            let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let weight = sun.interpolationWeight
            let horizontal = sun.instantHorizontalIrradiance(means, at: i, direct: output != .shortwave, weight: weight, next: &next)
            guard let shortwave else {
                if i < count {
                    result[i] = Float(output == .dni ? sun.instantDNI(horizontal) : horizontal)
                }
                continue
            }

            let total = Float(sun.instantHorizontalIrradiance(shortwave, at: i, direct: false, weight: weight, next: &nextShortwave))
            guard i < count else { continue }
            // Match the reader's Float precision before deriving DNI or diffuse.
            let direct = Float(horizontal)
            if output == .diffuse {
                result[i] = radiationResidual(shortwave: total, component: direct)
            } else {
                let bounded = total.isNaN ? direct : min(direct, total)
                result[i] = output == .dni ? Float(sun.instantDNI(Double(bounded))) : bounded
            }
        }
        return result
    }

    // Apply the 110% clear-sky limit through 10° and release it smoothly by 15°.
    private static let meinelBase = 0.7
    private static let meinelExponent = 0.678
    private static let dniTolerance = 1.1
    private static let dniLimitStart = sin(10 * Double.pi / 180)
    private static let dniLimitEnd = sin(15 * Double.pi / 180)
    private static let transmissionAtLimitEnd = meinelTransmission(dniLimitEnd)

    /// Smoothstep has zero slope at both ends of the transition.
    @inline(__always) static func smoothstep(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    struct ClearnessSample {
        let scale: Double
        let weight: Double
    }

    /// Site geometry reused across timestamps. Longitude is in radians.
    struct SolarSite {
        let sinLatitude, cosLatitude, longitude: Double

        init(latitude: Float, longitude: Float) {
            let radians = Double.pi / 180
            sinLatitude = sin(Double(latitude) * radians)
            cosLatitude = cos(Double(latitude) * radians)
            self.longitude = Double(longitude) * radians
        }
    }

    /// Common geometry and beam normalization for horizontal, normal and tilted irradiance.
    struct SolarBeamInterval {
        let sinDeclination, cosDeclination: Double
        // cos(zenith) = a + b cos(hour angle). All angles are in radians.
        private let a, b: Double
        let start, end, width, endCosZenith, extraterrestrialDNI: Double

        init(timestamp: Timestamp, site: SolarSite, width: Double) {
            let radians = Double.pi / 180
            let declination = Double(timestamp.getSunDeclination()) * radians
            sinDeclination = sin(declination)
            cosDeclination = cos(declination)
            a = site.sinLatitude * sinDeclination
            b = site.cosLatitude * cosDeclination
            let hour = Double(timestamp.hourWithFraction) - 12 + Double(timestamp.getSunEquationOfTime())
            end = (15 * hour * radians + site.longitude).remainder(dividingBy: 2 * .pi)
            start = end - width
            self.width = width
            endCosZenith = a + b * cos(end)
            let radius = Double(timestamp.getSunRadius())
            extraterrestrialDNI = Double(solarConstant) / (radius * radius)
        }

        @inline(__always) func cosZenith(at hourAngle: Double) -> Double {
            a + b * cos(hourAngle)
        }

        /// Integral of positive cos(zenith) and the sunlit hour-angle span.
        var daylightProjection: (integral: Double, sunlitWidth: Double) {
            // A fully sunlit interval needs no sunrise or sunset calculation.
            if minimumCosZenith >= 0 {
                return (a * width + b * (sin(end) - sin(start)), width)
            }
            guard a + b > 0 else { return (0, 0) }
            let limit = acos(-a / b)
            let lo = max(start, -limit)
            let hi = min(end, limit)
            var daylight = max(0, hi - lo)
            var integral = hi > lo ? a * (hi - lo) + b * (sin(hi) - sin(lo)) : 0
            // An interval crossing solar midnight can also include the previous sunset.
            if start < -.pi {
                let previous = max(start + 2 * .pi, -limit)
                if previous < limit {
                    daylight += limit - previous
                    integral += a * (limit - previous) + b * (sin(limit) - sin(previous))
                }
            }
            return (integral, daylight)
        }

        /// Include solar midnight when the interval crosses it.
        var minimumCosZenith: Double {
            start <= -.pi ? a - b : min(endCosZenith, cosZenith(at: start))
        }

        func instantDNI(_ horizontal: Double) -> Double {
            guard horizontal > 0, endCosZenith > 0 else { return horizontal.isNaN ? .nan : 0 }
            return limitedDNI(horizontal / endCosZenith, at: endCosZenith)
        }

        func limitedDNI(_ dni: Double, at mu: Double) -> Double {
            guard mu < dniLimitEnd, dni > 0 else { return dni }
            let limit = dniTolerance * extraterrestrialDNI * meinelTransmission(mu)
            guard dni > limit else { return dni }
            guard mu > dniLimitStart else { return limit }
            let weight = smoothstep((mu - dniLimitStart) / (dniLimitEnd - dniLimitStart))
            return limit + weight * (dni - limit)
        }

        /// Rounding near sunrise or sunset can imply a beam above the extraterrestrial flux.
        func daylightDNI(_ horizontal: Float, projection: Double) -> Double {
            min(Double(horizontal) * width / projection, extraterrestrialDNI)
        }

        /// Fade in interpolation from the horizon to 3° elevation.
        @inline(__always) var interpolationWeight: Double {
            endCosZenith > 0 ? smoothstep(minimumCosZenith / sin(3 * Double.pi / 180)) : 0
        }

        @inline(__always) func instantHorizontalIrradiance(_ means: [Float], at index: Int, direct: Bool, weight: Double, next: inout ClearnessSample?) -> Double {
            let following = next
            next = nil
            // The two inputs may have different lookahead availability.
            guard index < means.count, means[index].isFinite else { return .nan }
            let mean = means[index]
            guard endCosZenith > 0 else { return 0 }
            let endpoint = horizontalProfile(endCosZenith, direct: direct)
            guard endpoint > 0 else { return 0 }
            let profile = meanProfile(direct: direct)
            guard profile > 0 else { return 0 }
            let scale = Double(max(0, mean)) / profile
            if weight > 0 {
                next = ClearnessSample(scale: scale, weight: weight)
            }

            var interpolated = scale
            if let following {
                let fraction = 0.5 * min(weight, following.weight)
                interpolated += (following.scale - scale) * fraction
            }
            let horizontal = interpolated * endpoint
            if direct { return min(horizontal, extraterrestrialDNI * endCosZenith) }

            // A rounded sunrise mean can imply a very large shortwave flux.
            // Fade out the neighbour cap as the clear-sky signal rises to 5 W/m².
            let signal = profile * Double(solarConstant)
            guard endpoint > profile, signal < 5 else { return horizontal }
            let limit = extraterrestrialDNI * endCosZenith
            guard let following else { return min(horizontal, limit) }
            let limited = min(horizontal, following.scale * endpoint)
            return min(limited + (horizontal - limited) * smoothstep(signal / 5), limit)
        }

        @inline(__always) func meanProfile(direct: Bool) -> Double {
            var energy = 0.0
            for (angle, weight) in daylightSamples() {
                energy += weight * horizontalProfile(cosZenith(at: angle), direct: direct)
            }
            return energy / width
        }

        /// Invert the Meinel limit below the end of its low-sun transition.
        func cosZenithAtDNILimit(_ dni: Double) -> Double {
            let ratio = dni / (dniTolerance * extraterrestrialDNI)
            guard ratio < transmissionAtLimitEnd else { return .infinity }
            return pow(log(meinelBase) / log(ratio), 1 / meinelExponent)
        }

        func daylightSamples(beam: Double = 0, minimumProjection: Double = 0, panelCrossings: (Double, Double)? = nil) -> DaylightSamples {
            let threshold = minimumProjection - a
            guard threshold < b else { return DaylightSamples() }
            let limit = threshold <= -b ? Double.pi : acos(threshold / b)
            var samples = DaylightSamples(lower: max(start, -limit), upper: min(end, limit), panelCrossings: panelCrossings)
            // Include the previous sunset when the interval crosses solar midnight.
            if start < -.pi {
                samples.previous = (max(start + 2 * .pi, -limit), limit)
            }
            if beam > 0, minimumCosZenith < dniLimitEnd {
                // Split at the beam crossing and both ends of the 10–15° transition.
                samples.beamAngles = (hourAngle(at: cosZenithAtDNILimit(beam)), hourAngle(at: dniLimitStart), hourAngle(at: dniLimitEnd))
            }
            return samples
        }

        private func hourAngle(at projection: Double) -> Double {
            guard projection > a - b, projection < a + b else { return .infinity }
            return acos((projection - a) / b)
        }
    }

    /// Three-point Gauss-Legendre samples, weighted in radians of hour angle.
    struct DaylightSamples: Sequence, IteratorProtocol {
        var lower = 0.0
        var upper = 0.0
        var previous: (Double, Double)?
        var panelCrossings: (Double, Double)?
        var beamAngles: (Double, Double, Double)?

        private var center = 0.0
        private var halfWidth = 0.0
        private var offset = 0.0
        private var node = 0

        init(lower: Double = 0, upper: Double = 0, panelCrossings: (Double, Double)? = nil) {
            self.lower = lower
            self.upper = upper
            self.panelCrossings = panelCrossings
        }

        // Each beam threshold can be crossed on either side of solar noon.
        private func nextCrossing(_ angle: Double) -> Double {
            if lower < -angle { return -angle }
            return lower < angle ? angle : .infinity
        }

        mutating func next() -> (angle: Double, weight: Double)? {
            if node == 1 {
                node = 2
                return (center, halfWidth * 8 / 9)
            }
            if node == 2 {
                node = 0
                return (center + offset, halfWidth * 5 / 9)
            }
            if lower >= upper, let previous {
                (lower, upper) = previous
                self.previous = nil
            }
            guard lower < upper else { return nil }
            var end = upper
            if let (first, second) = panelCrossings {
                if first > lower { end = Swift.min(end, first) }
                if second > lower { end = Swift.min(end, second) }
            }
            if let (beam, startFade, endFade) = beamAngles {
                end = Swift.min(end, nextCrossing(beam))
                end = Swift.min(end, nextCrossing(startFade))
                end = Swift.min(end, nextCrossing(endFade))
            }
            center = (lower + end) * 0.5
            halfWidth = (end - lower) * 0.5
            offset = halfWidth * sqrt(3.0 / 5.0)
            lower = end
            node = 1
            return (center - offset, halfWidth * 5 / 9)
        }
    }

    @inline(__always) static func horizontalProfile(_ mu: Double, direct: Bool) -> Double {
        if direct { return mu * meinelTransmission(mu) }
        let projection = Float(mu)
        return projection < 0.005 ? 0 : Double(projection * exp(-0.057 / projection))
    }

    /// Meinel & Meinel (1976) direct-beam transmission with relative air mass 1/mu.
    private static func meinelTransmission(_ mu: Double) -> Double {
        guard mu > 0 else { return 0 }
        return pow(meinelBase, pow(1 / mu, meinelExponent))
    }
}
