import Foundation

extension Zensun {
    /// Calculate DNI based on zenith angle
    public static func calculateInstantDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let site = BeamSite(latitude: latitude, longitude: longitude)
        return zip(directRadiation, timerange).map { horizontal, timestamp in
            guard horizontal > 0 else { return horizontal.isNaN ? .nan : 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: 0)
            return Float(sun.instantBeam(Double(horizontal), at: sun.mu).dni)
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
        let site = BeamSite(latitude: latitude, longitude: longitude)
        let dni = zip(horizontal, fine).map { mean, timestamp -> Float in
            if mean.isNaN { return .nan }
            guard mean > 0 else { return 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let mu = sun.midpoint
            return Float(sun.instantBeam(sun.beam(mean, at: mu) * mu, at: mu).dni)
        }
        return dni.mean(by: samples)
    }

    /// Convert a mean direct horizontal irradiance over the preceding interval to DNI.
    public static func calculateBackwardsDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, convertToInstant: Bool = false) -> [Float] {
        if convertToInstant {
            return calculateInstantRadiation(directRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: .dni)
        }
        // For the backwards mean, assume horizontal irradiance varies with
        // z = max(cos(zenith), 0). Normalize by its integral to preserve the input mean.
        // Apply the same 87° zenith limit as calculateInstantDNI at every instant:
        // mean DNI = mean horizontal * integral(z / max(z, cutoff)) / integral(z).
        let radians = Double.pi / 180
        let site = BeamSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * radians / 240

        return zip(directRadiation, timerange).map { horizontal, timestamp in
            if horizontal.isNaN { return .nan }
            guard horizontal > 0 else { return 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.projection
            guard projection > 0 else { return 0 }
            return Float(sun.meanBeam(horizontal, projection: projection).dni)
        }
    }

    static func calculateInstantDirectRadiation(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        calculateInstantRadiation(directRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: .direct)
    }

    static func calculateInstantShortwaveRadiation(shortwaveRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        calculateInstantRadiation(shortwaveRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: .shortwave)
    }

    private enum InstantRadiationOutput {
        case direct, dni, shortwave
    }

    /// Walk backwards to reuse the next interval's clearness without another array.
    private static func calculateInstantRadiation(_ means: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, output: InstantRadiationOutput) -> [Float] {
        let site = BeamSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * (.pi / 180) / 240
        let count = min(timerange.count, means.count)
        var result = [Float](repeating: 0, count: count)
        var next: Clearness?
        for i in (0..<min(count + 1, means.count)).reversed() {
            let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let horizontal = sun.instantHorizontal(means[i], direct: output != .shortwave, next: &next)
            guard i < count else { continue }
            result[i] = Float(output == .dni ? sun.instantBeam(horizontal, at: sun.mu).dni : horizontal)
        }
        return result
    }

    static let dniCutoff = sin(3 * Double.pi / 180)

    /// Apply the pvlib-style 110% clear-sky bound through 10° elevation.
    /// Release it smoothly by 15° using the endpoint or interval midpoint.
    private static func dniLimitWeight(_ mu: Double) -> Double {
        let full = sin(10 * Double.pi / 180)
        let release = sin(15 * Double.pi / 180)
        return smoothstep((release - mu) / (release - full))
    }

    private static func limitedDNI(_ dni: Double, clearSky: Double, weight: Double) -> Double {
        let limit = 1.1 * clearSky
        guard dni > limit else { return dni }
        return limit + (1 - weight) * (dni - limit)
    }

    /// Smoothstep has zero slope at both ends of the transition.
    @inline(__always) static func smoothstep(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    struct Clearness {
        let scale: Double
        let weight: Double
    }

    /// Double precision for the difference of the two low-sun integrals.
    struct BeamSite {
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
        let a, b, start, end, width, mu, maximumBeam: Double

        init(timestamp: Timestamp, site: BeamSite, width: Double) {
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
            mu = a + b * cos(end)
            let radius = Double(timestamp.getSunRadius())
            maximumBeam = Double(solarConstant) / (radius * radius)
        }

        var projection: Double {
            // A fully sunlit interval needs no sunrise or sunset calculation.
            if minimumProjection >= 0 {
                return a * width + b * (sin(end) - sin(start))
            }
            return positiveSolarIntegral(a: a, b: b, start: start, end: end)
        }

        var midpoint: Double { a + b * cos(end - width / 2) }

        /// Include solar midnight when the interval crosses it.
        var minimumProjection: Double {
            start <= -.pi ? a - b : min(mu, a + b * cos(start))
        }

        /// Keep the geometric cutoff separate from the clear-sky correction.
        /// A tilted panel applies the cutoff when projecting the beam onto its surface.
        func instantBeam(_ horizontal: Double, at mu: Double) -> (beam: Double, dni: Double) {
            if horizontal.isNaN { return (.nan, .nan) }
            guard mu > 0, horizontal > 0 else { return (0, 0) }
            let dni = horizontal / max(mu, dniCutoff)
            let weight = dniLimitWeight(mu)
            guard weight > 0 else { return (dni, dni) }
            let limited = limitedDNI(dni, clearSky: maximumBeam * meinelTransmission(mu), weight: weight)
            return (limited / min(1, mu / dniCutoff), limited)
        }

        /// Panel incidence applies the 3° cutoff separately. Return the constant
        /// daylight beam for that calculation and its full-interval mean DNI.
        func meanBeam(_ horizontal: Float, projection: Double) -> (beam: Double, dni: Double) {
            guard horizontal > 0 else { return (0, 0) }
            let beam = min(Double(horizontal) * width / projection, maximumBeam)
            let weight = dniLimitWeight(midpoint)
            // z / max(z, c) = (z - max(z - c, 0)) / c. Above the cutoff
            // throughout the interval the integral is simply the step width.
            var fraction = 1.0
            if minimumProjection < dniCutoff {
                let excess = positiveSolarIntegral(a: a - dniCutoff, b: b, start: start, end: end)
                fraction = (projection - excess) / (dniCutoff * width)
            }
            let dni = beam * fraction
            guard weight > 0, fraction > 0 else { return (beam, dni) }
            let clearSky = maximumBeam * daylightIntegral { angle in
                meinelTransmission(a + b * cos(angle))
            } / width
            let limited = limitedDNI(dni, clearSky: clearSky, weight: weight)
            return (limited / fraction, limited)
        }

        /// Fade in interpolation from the horizon to the 3° DNI cutoff.
        @inline(__always) var interpolationWeight: Double {
            smoothstep(minimumProjection / dniCutoff)
        }

        @inline(__always) func instantHorizontal(_ mean: Float, direct: Bool, next: inout Clearness?) -> Double {
            let following = next
            next = nil
            guard mean.isFinite else { return .nan }
            guard mu > 0 else { return 0 }
            let endpoint = direct ? directHorizontalProfile(mu) : haurwitzProfile(mu)
            guard endpoint > 0 else { return 0 }
            let profile = direct ? meanDirectProfile : meanShortwaveProfile
            guard profile > 0 else { return 0 }
            let scale = Double(max(0, mean)) / profile
            let weight = interpolationWeight
            if weight > 0 {
                next = Clearness(scale: scale, weight: weight)
            }

            var interpolated = scale
            if let following {
                let fraction = 0.5 * min(weight, following.weight)
                interpolated += (following.scale - scale) * fraction
            }
            let horizontal = interpolated * endpoint
            if direct { return min(horizontal, maximumBeam * mu) }

            // A rounded sunrise mean can imply a very large shortwave flux.
            // Fade out the neighbour cap as the clear-sky signal rises to 5 W/m².
            let signal = profile * Double(solarConstant)
            guard endpoint > profile, signal < 5 else { return horizontal }
            let limit = maximumBeam * mu
            guard let following else { return min(horizontal, limit) }
            let limited = min(horizontal, following.scale * endpoint)
            return min(limited + (horizontal - limited) * smoothstep(signal / 5), limit)
        }

        /// Normalize the Meinel profile to the interval mean and evaluate it at the given projection.
        func beam(_ horizontal: Float, at mu: Double) -> Double {
            guard mu > 0, horizontal > 0 else { return 0 }
            let profile = meanDirectProfile
            guard profile > 0 else { return 0 }
            let transmission = meinelTransmission(mu)
            return min(Double(horizontal) * transmission / profile, maximumBeam)
        }

        var meanShortwaveProfile: Double {
            daylightIntegral { angle in
                haurwitzProfile(a + b * cos(angle))
            } / width
        }

        var meanDirectProfile: Double {
            daylightIntegral { angle in
                directHorizontalProfile(a + b * cos(angle))
            } / width
        }

        /// Include the previous sunset when the interval crosses solar midnight.
        func daylightIntegral(splitAtCutoff: Bool = false, _ integrand: (Double) -> Double) -> Double {
            guard a + b > 0 else { return 0 }
            let limit = a >= b ? Double.pi : acos(-a / b)
            let current = integrate(from: max(start, -limit), to: min(end, limit), splitAtCutoff: splitAtCutoff, integrand)
            guard start < -.pi else { return current }
            return current + integrate(from: max(start + 2 * .pi, -limit), to: limit, splitAtCutoff: splitAtCutoff, integrand)
        }

        // The low-sun cap changes slope at 3° on a tracking panel. Integrate
        // each side separately so a short sunrise segment keeps its full weight.
        private func integrate(from lo: Double, to hi: Double, splitAtCutoff: Bool, _ integrand: (Double) -> Double) -> Double {
            let cutoff = dniCutoff
            guard splitAtCutoff, abs(cutoff - a) < b else {
                return solarQuadrature(from: lo, to: hi, integrand: integrand)
            }
            let limit = acos((cutoff - a) / b)
            return solarQuadrature(from: lo, to: min(hi, -limit), integrand: integrand)
                + solarQuadrature(from: max(lo, -limit), to: min(hi, limit), integrand: integrand)
                + solarQuadrature(from: max(lo, limit), to: hi, integrand: integrand)
        }
    }

    @inline(__always) static func haurwitzProfile(_ mu: Double) -> Double {
        Double(SolarIntegral.clearSkyProfile(mu: Float(mu), direct: false))
    }

    /// Meinel & Meinel (1976) direct-beam transmission with relative air mass 1/mu.
    private static func meinelTransmission(_ mu: Double) -> Double {
        guard mu > 0 else { return 0 }
        return pow(0.7, pow(1 / mu, 0.678))
    }

    static func directHorizontalProfile(_ mu: Double) -> Double {
        mu * meinelTransmission(mu)
    }

    /// Three-point Gauss-Legendre quadrature over the sunlit hour angles.
    private static func solarQuadrature(from lo: Double, to hi: Double, integrand: (Double) -> Double) -> Double {
        guard hi > lo else { return 0 }
        let center = (lo + hi) * 0.5
        let halfWidth = (hi - lo) * 0.5
        let offset = halfWidth * sqrt(3.0 / 5.0)
        let left = integrand(center - offset)
        let middle = integrand(center)
        let right = integrand(center + offset)
        return halfWidth * (5 * (left + right) + 8 * middle) / 9
    }

    /// Integral of max(a + b cos(h), 0) over the hour-angle interval.
    private static func positiveSolarIntegral(a: Double, b: Double, start: Double, end: Double) -> Double {
        guard a + b > 0 else { return 0 }
        if a >= b {
            return a * (end - start) + b * (sin(end) - sin(start))
        }
        let limit = acos(-a / b)
        let lo = max(start, -limit)
        let hi = min(end, limit)
        var integral = hi > lo ? a * (hi - lo) + b * (sin(hi) - sin(lo)) : 0
        // An interval crossing solar midnight can also include the previous sunset.
        if start < -.pi {
            let previous = max(start + 2 * .pi, -limit)
            if previous < limit {
                integral += a * (limit - previous) + b * (sin(limit) - sin(previous))
            }
        }
        return integral
    }
}
