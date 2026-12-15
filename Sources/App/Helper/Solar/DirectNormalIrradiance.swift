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

    /// Calculate DNI using super sampling
    public static func calculateBackwardsDNISupersampled(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt, samples: Int = 60) -> [Float] {
        // Shift timerange by dt and increase time resolution
        let dtNew = timerange.dtSeconds / samples
        let timeSuperSampled = timerange.range.add(-timerange.dtSeconds + dtNew).range(dtSeconds: dtNew)
        let dhiBackwardsSuperSamled = directRadiation.interpolateSolarBackwards(timeOld: timerange, timeNew: timeSuperSampled, latitude: latitude, longitude: longitude, scalefactor: 1000)

        let averagedToInstant = backwardsAveragedToInstantFactor(time: timeSuperSampled, latitude: latitude, longitude: longitude)
        let dhiSuperSamled = zip(dhiBackwardsSuperSamled, averagedToInstant).map(*)

        let dniSuperSampled = calculateInstantDNI(directRadiation: dhiSuperSamled, latitude: latitude, longitude: longitude, timerange: timeSuperSampled)

        /// return instant values
        // return (0..<timerange.count).map { dhiBackwardsSuperSamled[Swift.min($0 * samples + samples, dhiBackwardsSuperSamled.count-1)] }

        let dni = dniSuperSampled.mean(by: samples)

        return dni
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

            let dec = Double(timestamp.getSunDeclination()) * radians
            let a = sin(lat) * sin(dec)
            let b = cos(lat) * cos(dec)
            let hour = Double(timestamp.hourWithFraction) - 12 + Double(timestamp.getSunEquationOfTime())
            let end = ((15 * hour + Double(longitude)) * radians).remainder(dividingBy: 2 * .pi)
            let start = end - width
            // A rounded horizontal input can imply an unphysical beam when only
            // a fraction of the interval is sunlit. Bound the beam before applying
            // the 87° zenith correction, so the result tends to zero at the horizon.
            let radius = Double(timestamp.getSunRadius())
            let maximumBeam = Double(solarConstant) / (radius * radius)
            if output != .meanDNI {
                let mu = a + b * cos(end)
                guard mu > 0 else { return 0 }
                let factor = dniInstantFactor(a: a, b: b, start: start, end: end, mu: mu)
                let beam = min(Double(horizontal) * factor, maximumBeam)
                // Project the beam once. The low-sun divisor only applies when recovering DNI.
                let direct = beam * mu
                return Float(output == .instantHorizontal ? direct : direct / max(mu, cutoff))
            }

            let projection = positiveSolarIntegral(a: a, b: b, start: start, end: end)
            guard projection > 0 else { return 0 }

            // z / max(z, c) = (z - max(z - c, 0)) / c. Double precision
            // avoids cancellation when subtracting the two nearly equal integrals.
            let excess = positiveSolarIntegral(a: a - cutoff, b: b, start: start, end: end)
            let normal = (projection - excess) / cutoff
            let beam = min(Double(horizontal) * width / projection, maximumBeam)
            return Float(beam * normal / width)
        }
    }

    /// For a direct beam B(h) = k T(h), the input is the mean of mu(h) B(h).
    /// Eliminate k with the horizontal integral, then evaluate B at the endpoint.
    private static func dniInstantFactor(a: Double, b: Double, start: Double, end: Double, mu: Double) -> Double {
        let daylight = a >= b ? Double.pi : acos(-a / b)
        var integral = directHorizontalIntegral(a: a, b: b, from: max(start, -daylight), to: end)
        if start < -.pi {
            integral += directHorizontalIntegral(a: a, b: b, from: max(start + 2 * .pi, -daylight), to: daylight)
        }
        guard integral > 0 else { return 0 }
        let endpoint = directHorizontalProfile(mu) / mu
        return endpoint * (end - start) / integral
    }

    /// Meinel & Meinel (1976) direct-beam transmission with relative air mass 1/mu,
    /// projected onto a horizontal surface. Only the shape within the interval is used.
    private static func directHorizontalProfile(_ mu: Double) -> Double {
        guard mu > 0 else { return 0 }
        return mu * pow(0.7, pow(1 / mu, 0.678))
    }

    /// Three-point Gauss-Legendre quadrature over the sunlit hour angles.
    private static func directHorizontalIntegral(a: Double, b: Double, from lo: Double, to hi: Double) -> Double {
        guard hi > lo else { return 0 }
        let center = (lo + hi) * 0.5
        let halfWidth = (hi - lo) * 0.5
        let offset = halfWidth * sqrt(3.0 / 5.0)
        let left = directHorizontalProfile(a + b * cos(center - offset))
        let middle = directHorizontalProfile(a + b * cos(center))
        let right = directHorizontalProfile(a + b * cos(center + offset))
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
