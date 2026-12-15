import Foundation

extension Zensun {
    /// Calculate DNI based on zenith angle
    public static func calculateInstantDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        var out = [Float]()
        out.reserveCapacity(directRadiation.count)

        for (dhi, timestamp) in zip(directRadiation, timerange) {
            // direct horizontal irradiation
            if dhi.isNaN {
                out.append(.nan)
                continue
            }
            if dhi <= 0 {
                out.append(0)
                continue
            }

            let decang = timestamp.getSunDeclination()
            let eqtime = timestamp.getSunEquationOfTime()

            let latsun = decang
            /// universal time
            let ut = timestamp.hourWithFraction
            let t1 = (90 - latsun).degreesToRadians

            let lonsun = -15.0 * (ut - 12.0 + eqtime)

            /// longitude of sun
            let p1 = lonsun.degreesToRadians
            let t0 = (90 - latitude).degreesToRadians

            /// longitude of point
            let p0 = longitude.degreesToRadians
            let zz = cos(t0) * cos(t1) + sin(t0) * sin(t1) * cos(p1 - p0)
            if zz <= 0 {
                out.append(0)
                continue
            }
            let b = max(zz, cos(Float(87).degreesToRadians))
            let dni = dhi / b
            out.append(dni)
        }
        return out
    }

    /// Reference mean DNI using one-minute samples for hourly inputs by default.
    /// Sample each Meinel subinterval at its midpoint to avoid an endpoint time shift.
    public static func calculateBackwardsDNISupersampled(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, samples: Int = 60) -> [Float] {
        precondition(samples > 0 && timerange.dtSeconds.isMultiple(of: samples), "Samples must split the interval into whole seconds")
        let dt = timerange.dtSeconds / samples
        let fine = TimerangeDt(start: timerange.range.lowerBound.add(dt - timerange.dtSeconds), nTime: timerange.count * samples, dtSeconds: dt)
        let horizontal = directRadiation.interpolate(type: .solar_direct_backwards_averaged, timeOld: timerange, timeNew: fine, latitude: latitude, longitude: longitude, scalefactor: 1000)
        let radians = Double.pi / 180
        let cutoff = cos(87 * radians)
        let width = Double(dt) * radians / 240
        let dni = zip(horizontal, fine).map { mean, timestamp -> Float in
            if mean.isNaN { return .nan }
            guard mean > 0 else { return 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, latitude: Double(latitude) * radians, longitude: Double(longitude) * radians, width: width)
            let mu = sun.a + sun.b * cos(sun.end - width / 2)
            return Float(sun.beam(mean, at: mu) * mu / max(mu, cutoff))
        }
        return dni.mean(by: samples)
    }

    /// Convert a mean direct horizontal irradiance over the preceding interval to DNI.
    public static func calculateBackwardsDNI(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, convertToInstant: Bool = false) -> [Float] {
        calculateDirectRadiation(directRadiation: directRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: convertToInstant ? .instantDNI : .meanDNI)
    }

    /// Estimate direct horizontal irradiance at the end of each averaging interval.
    static func calculateInstantDirectRadiation(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        calculateDirectRadiation(directRadiation: directRadiation, latitude: latitude, longitude: longitude, timerange: timerange, output: .instantHorizontal)
    }

    private enum DirectRadiationOutput {
        case meanDNI, instantDNI, instantHorizontal
    }

    private static func calculateDirectRadiation(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, output: DirectRadiationOutput) -> [Float] {
        // For the backwards mean, assume horizontal irradiance varies with
        // z = max(cos(zenith), 0). Normalize by its integral to preserve the input mean.
        // Apply the same 87° zenith limit as calculateInstantDNI at every instant:
        // mean DNI = mean horizontal * integral(z / max(z, cutoff)) / integral(z).
        let radians = Double.pi / 180
        let cutoff = cos(87 * radians)
        let lat = Double(latitude) * radians
        let width = Double(timerange.dtSeconds) * radians / 240

        return zip(directRadiation, timerange).map { horizontal, timestamp in
            if horizontal.isNaN { return .nan }
            guard horizontal > 0 else { return 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, latitude: lat, longitude: Double(longitude) * radians, width: width)
            if output != .meanDNI {
                guard sun.mu > 0 else { return 0 }
                let direct = sun.instantBeam(horizontal) * sun.mu
                return Float(output == .instantHorizontal ? direct : direct / max(sun.mu, cutoff))
            }

            let projection = sun.projection
            guard projection > 0 else { return 0 }
            // z / max(z, c) = (z - max(z - c, 0)) / c. Double precision
            // avoids cancellation when subtracting the two nearly equal integrals.
            let excess = positiveSolarIntegral(a: sun.a - cutoff, b: sun.b, start: sun.start, end: sun.end)
            let normal = (projection - excess) / cutoff
            return Float(sun.meanBeam(horizontal, projection: projection) * normal / width)
        }
    }

    /// Common geometry and beam normalization for horizontal, normal and tilted irradiance.
    struct SolarBeamInterval {
        let declination: Double
        let a, b, start, end, width, mu, maximumBeam: Double

        init(timestamp: Timestamp, latitude: Double, longitude: Double, width: Double) {
            let radians = Double.pi / 180
            declination = Double(timestamp.getSunDeclination()) * radians
            a = sin(latitude) * sin(declination)
            b = cos(latitude) * cos(declination)
            let hour = Double(timestamp.hourWithFraction) - 12 + Double(timestamp.getSunEquationOfTime())
            end = (15 * hour * radians + longitude).remainder(dividingBy: 2 * .pi)
            start = end - width
            self.width = width
            mu = a + b * cos(end)
            let radius = Double(timestamp.getSunRadius())
            maximumBeam = Double(solarConstant) / (radius * radius)
        }

        var projection: Double {
            positiveSolarIntegral(a: a, b: b, start: start, end: end)
        }

        // Cap the inferred beam before the low-sun correction. Rounding can imply
        // an unphysical intensity when only a fraction of the interval is sunlit.
        func meanBeam(_ horizontal: Float, projection: Double) -> Double {
            min(Double(horizontal) * width / projection, maximumBeam)
        }

        func instantBeam(_ horizontal: Float) -> Double {
            beam(horizontal, at: mu)
        }

        /// Normalize the Meinel profile to the interval mean and evaluate it at the given projection.
        func beam(_ horizontal: Float, at mu: Double) -> Double {
            guard mu > 0, horizontal > 0 else { return 0 }
            let integral = daylightIntegral { angle in
                directHorizontalProfile(a + b * cos(angle))
            }
            guard integral > 0 else { return 0 }
            let transmission = directHorizontalProfile(mu) / mu
            return min(Double(horizontal) * transmission * width / integral, maximumBeam)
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
            let cutoff = sin(3 * Double.pi / 180)
            guard splitAtCutoff, abs(cutoff - a) < b else {
                return solarQuadrature(from: lo, to: hi, integrand: integrand)
            }
            let limit = acos((cutoff - a) / b)
            return solarQuadrature(from: lo, to: min(hi, -limit), integrand: integrand)
                + solarQuadrature(from: max(lo, -limit), to: min(hi, limit), integrand: integrand)
                + solarQuadrature(from: max(lo, limit), to: hi, integrand: integrand)
        }
    }

    /// Meinel & Meinel (1976) direct-beam transmission with relative air mass 1/mu,
    /// projected onto a horizontal surface. Only the shape within the interval is used.
    static func directHorizontalProfile(_ mu: Double) -> Double {
        guard mu > 0 else { return 0 }
        return mu * pow(0.7, pow(1 / mu, 0.678))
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
