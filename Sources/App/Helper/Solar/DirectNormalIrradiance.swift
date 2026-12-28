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
        let width = SolarBeamInterval.hourAngleWidth(seconds: dt)
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let dni = zip(horizontal, fine).map { mean, timestamp -> Float in
            guard mean > 0 else { return mean.isNaN ? .nan : 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let mu = sun.cosZenith(at: sun.end - width / 2)
            guard mu > 0 else { return 0 }
            let profile = sun.meanProfiles(direct: true, shortwave: false).direct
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
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = SolarBeamInterval.hourAngleWidth(seconds: timerange.dtSeconds)

        return zip(directRadiation, timerange).map { horizontal, timestamp in
            guard horizontal > 0 else { return horizontal.isNaN ? .nan : 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.daylightProjection.integral
            guard projection > 0 else { return 0 }
            let beam = sun.daylightDNI(horizontal, projection: projection)
            guard sun.minimumCosZenith < lowSunLimitEnd else { return Float(beam) }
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
        let width = SolarBeamInterval.hourAngleWidth(seconds: timerange.dtSeconds)
        return zip(directSpread, timerange).map { spread, timestamp in
            guard spread > 0 else { return spread.isNaN ? .nan : 0 }
            let projection = SolarBeamInterval(timestamp: timestamp, site: site, width: width).daylightProjection
            guard projection.integral > 0 else { return 0 }
            return Float(Double(spread) * projection.sunlitWidth / projection.integral)
        }
    }

    /// The second horizontal component supplied alongside direct radiation.
    enum RadiationComponent {
        case diffuse([Float])
        case shortwave([Float])

        var count: Int {
            switch self {
            case .diffuse(let values), .shortwave(let values): return values.count
            }
        }

        @inline(__always) func total(at index: Int, direct: Float) -> Float {
            switch self {
            case .diffuse(let values): return direct + values[index]
            case .shortwave(let values): return values[index]
            }
        }
    }

    enum InstantRadiationOutput {
        case direct, diffuse, dni, shortwave, tilted(SolarPanel)
    }

    /// Walk backwards so the direct and shortwave profiles share one solar position
    /// per timestamp. Only the next clearness index for each profile is needed.
    static func calculateInstantRadiation(_ means: [Float], component: RadiationComponent? = nil, latitude: Float, longitude: Float, timerange: TimerangeDt, output: InstantRadiationOutput) -> [Float] {
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = SolarBeamInterval.hourAngleWidth(seconds: timerange.dtSeconds)
        let count = min(timerange.count, means.count, component?.count ?? means.count)
        var result = [Float](repeating: 0, count: count)
        var next: ClearnessSample?
        var nextShortwave: ClearnessSample?
        let directProfile = if case .shortwave = output { false } else { true }
        let needsShortwave = !directProfile || component != nil
        let isDNI = if case .dni = output { true } else { false }
        // Only an independent shortwave series can provide lookahead beyond direct.
        let available = if case .shortwave(let values) = component { max(means.count, values.count) } else { means.count }
        for i in (0..<min(count + 1, available)).reversed() {
            let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let weight = sun.interpolationWeight
            let profiles = sun.endCosZenith > 0
                ? sun.meanProfiles(direct: directProfile, shortwave: needsShortwave)
                : ProfileMeans(direct: 0, shortwave: 0)
            let profile = directProfile ? profiles.direct : profiles.shortwave
            // The two inputs may have different lookahead availability.
            let mean = i < means.count ? means[i] : .nan
            let (horizontal, sample) = sun.instantHorizontalIrradiance(mean, direct: directProfile, profile: profile, weight: weight, following: next)
            next = sample
            guard let component else {
                if i < count {
                    result[i] = Float(isDNI ? sun.instantDNI(horizontal) : horizontal)
                }
                continue
            }

            let totalMean = i < component.count ? component.total(at: i, direct: mean) : .nan
            let (total, shortwaveSample) = sun.instantHorizontalIrradiance(totalMean, direct: false, profile: profiles.shortwave, weight: weight, following: nextShortwave)
            nextShortwave = shortwaveSample
            guard i < count else { continue }
            switch output {
            case .tilted(let panel):
                result[i] = panel.instantIrradiance(direct: horizontal, total: total, site: site, sun: sun)
            case .diffuse:
                result[i] = radiationResidual(shortwave: Float(total), component: Float(horizontal))
            case .direct, .dni, .shortwave:
                // Match the reader's Float precision when bounding direct by shortwave.
                let direct = total.isNaN ? Float(horizontal) : min(Float(horizontal), Float(total))
                result[i] = isDNI ? Float(sun.instantDNI(Double(direct))) : direct
            }
        }
        return result
    }

    // Apply the 110% clear-sky limit through 10° and release it smoothly by 15°.
    private static let meinelBase = 0.7
    private static let meinelExponent = 0.678
    static let lowSunTolerance = 1.1
    private static let lowSunLimitStart = sin(10 * Double.pi / 180)
    private static let lowSunLimitEnd = sin(15 * Double.pi / 180)
    private static let transmissionAtLimitEnd = meinelTransmission(lowSunLimitEnd)

    /// Shared by DNI and the clear-sky scale used for instantaneous radiation forecasts.
    static func applyLowSunLimit(_ value: Double, limit: Double, at mu: Double) -> Double {
        guard value > limit, mu < lowSunLimitEnd else { return value }
        guard mu > lowSunLimitStart else { return limit }
        let weight = smoothstep((mu - lowSunLimitStart) / (lowSunLimitEnd - lowSunLimitStart))
        return limit + weight * (value - limit)
    }

    /// Smoothstep has zero slope at both ends of the transition.
    @inline(__always) static func smoothstep(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    fileprivate struct ProfileMeans {
        let direct, shortwave: Double
    }

    fileprivate struct ClearnessSample {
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

        /// Solar hour angle advances by one degree every four minutes.
        static func hourAngleWidth(seconds: Int) -> Double {
            Double(seconds) * (.pi / 180) / 240
        }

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
            let (current, previous) = daylight()
            let first = projectionIntegral(current)
            guard let previous else { return first }
            let second = projectionIntegral(previous)
            return (first.integral + second.integral, first.sunlitWidth + second.sunlitWidth)
        }

        private func projectionIntegral(_ interval: Range<Double>) -> (integral: Double, sunlitWidth: Double) {
            guard !interval.isEmpty else { return (0, 0) }
            let lo = interval.lowerBound
            let hi = interval.upperBound
            return (a * (hi - lo) + b * (sin(hi) - sin(lo)), hi - lo)
        }

        /// Clip at the requested elevation, including the previous sunset across solar midnight.
        @inline(__always) private func daylight(minimumProjection: Double = 0) -> (current: Range<Double>, previous: Range<Double>?) {
            // Keep the solar-midnight split for panel crossings on polar days.
            if start >= -.pi, minimumCosZenith >= minimumProjection { return (start..<end, nil) }
            let threshold = minimumProjection - a
            guard threshold < b else { return (0..<0, nil) }
            let limit = threshold <= -b ? Double.pi : acos(threshold / b)
            let current = (start..<end).clamped(to: -limit..<limit)
            guard start < -.pi else { return (current, nil) }
            let previous = max(start + 2 * .pi, -limit)
            return (current, previous < limit ? previous..<limit : nil)
        }

        /// Include solar midnight when the interval crosses it.
        @inline(__always) var minimumCosZenith: Double {
            start <= -.pi ? a - b : min(endCosZenith, cosZenith(at: start))
        }

        func instantDNI(_ horizontal: Double) -> Double {
            guard horizontal > 0, endCosZenith > 0 else { return horizontal.isNaN ? .nan : 0 }
            return limitedDNI(horizontal / endCosZenith, at: endCosZenith)
        }

        func limitedDNI(_ dni: Double, at mu: Double) -> Double {
            guard mu < lowSunLimitEnd, dni > 0 else { return dni }
            let limit = lowSunTolerance * extraterrestrialDNI * meinelTransmission(mu)
            return applyLowSunLimit(dni, limit: limit, at: mu)
        }

        /// Rounding near sunrise or sunset can imply a beam above the extraterrestrial flux.
        func daylightDNI(_ horizontal: Float, projection: Double) -> Double {
            min(Double(horizontal) * width / projection, extraterrestrialDNI)
        }

        /// Fade in interpolation from the horizon to 3° elevation.
        @inline(__always) var interpolationWeight: Double {
            endCosZenith > 0 ? smoothstep(minimumCosZenith / sin(3 * Double.pi / 180)) : 0
        }

        @inline(__always) fileprivate func instantHorizontalIrradiance(_ mean: Float, direct: Bool, profile: Double, weight: Double, following: ClearnessSample?) -> (irradiance: Double, sample: ClearnessSample?) {
            guard mean.isFinite else { return (.nan, nil) }
            guard profile > 0 else { return (0, nil) }
            let endpoint = horizontalProfile(endCosZenith, direct: direct)
            guard endpoint > 0 else { return (0, nil) }
            let scale = Double(max(0, mean)) / profile
            let sample = weight > 0 ? ClearnessSample(scale: scale, weight: weight) : nil
            let interpolated: Double
            if let following {
                let fraction = 0.5 * min(weight, following.weight)
                interpolated = scale + (following.scale - scale) * fraction
            } else {
                interpolated = scale
            }
            let horizontal = interpolated * endpoint
            let limit = extraterrestrialDNI * endCosZenith
            if direct { return (min(horizontal, limit), sample) }

            // A rounded sunrise mean can imply a very large shortwave flux.
            // Fade out the neighbour cap as the clear-sky signal rises to 5 W/m².
            let signal = profile * Double(solarConstant)
            guard endpoint > profile, signal < 5 else { return (horizontal, sample) }
            guard let following else { return (min(horizontal, limit), sample) }
            let limited = min(horizontal, following.scale * endpoint)
            return (min(limited + (horizontal - limited) * smoothstep(signal / 5), limit), sample)
        }

        /// Both profiles use the same daylight bounds and zenith samples.
        @inline(__always) fileprivate func meanProfiles(direct: Bool, shortwave: Bool) -> ProfileMeans {
            var beam = 0.0
            var global = 0.0
            for (angle, weight) in daylightSamples() {
                let mu = cosZenith(at: angle)
                if direct { beam += weight * horizontalProfile(mu, direct: true) }
                if shortwave { global += weight * horizontalProfile(mu, direct: false) }
            }
            return ProfileMeans(direct: beam / width, shortwave: global / width)
        }

        /// Invert the Meinel limit below the end of its low-sun transition.
        func cosZenithAtDNILimit(_ dni: Double) -> Double {
            let ratio = dni / (lowSunTolerance * extraterrestrialDNI)
            guard ratio < transmissionAtLimitEnd else { return .infinity }
            return pow(log(meinelBase) / log(ratio), 1 / meinelExponent)
        }

        @inline(__always) func daylightSamples(beam: Double = 0, minimumProjection: Double = 0, panelCrossings: (Double, Double)? = nil) -> DaylightSamples {
            let (current, previous) = daylight(minimumProjection: minimumProjection)
            // Split at the beam crossing and both ends of the 10–15° transition.
            let beamAngles: BeamAngles? = if beam > 0, minimumCosZenith < lowSunLimitEnd {
                BeamAngles(crossing: hourAngle(at: cosZenithAtDNILimit(beam)),
                           startFade: hourAngle(at: lowSunLimitStart),
                           endFade: hourAngle(at: lowSunLimitEnd))
            } else {
                nil
            }
            return DaylightSamples(current: current, previous: previous, panelCrossings: panelCrossings, beamAngles: beamAngles)
        }

        private func hourAngle(at projection: Double) -> Double {
            guard projection > a - b, projection < a + b else { return .infinity }
            return acos((projection - a) / b)
        }
    }

    struct BeamAngles {
        let crossing, startFade, endFade: Double
    }

    /// Three-point Gauss-Legendre samples, weighted in radians of hour angle.
    struct DaylightSamples: Sequence, IteratorProtocol {
        private var current: Range<Double>
        private var previous: Range<Double>?
        private let panelCrossings: (Double, Double)?
        private let beamAngles: BeamAngles?

        private enum Node {
            case left
            case middle(center: Double, halfWidth: Double, right: Double)
            case right(angle: Double, weight: Double)
        }
        private var node = Node.left

        init(current: Range<Double>, previous: Range<Double>?, panelCrossings: (Double, Double)?, beamAngles: BeamAngles?) {
            self.current = current
            self.previous = previous
            self.panelCrossings = panelCrossings
            self.beamAngles = beamAngles
        }

        // Each beam threshold can be crossed on either side of solar noon.
        private func nextCrossing(_ angle: Double) -> Double {
            let lower = current.lowerBound
            if lower < -angle { return -angle }
            return lower < angle ? angle : .infinity
        }

        @inline(__always) mutating func next() -> (angle: Double, weight: Double)? {
            switch node {
            case .middle(let center, let halfWidth, let right):
                node = .right(angle: right, weight: halfWidth * 5 / 9)
                return (center, halfWidth * 8 / 9)
            case .right(let angle, let weight):
                node = .left
                return (angle, weight)
            case .left:
                break
            }

            if current.isEmpty, let previous {
                current = previous
                self.previous = nil
            }
            guard !current.isEmpty else { return nil }
            let lower = current.lowerBound
            var end = current.upperBound
            if let (first, second) = panelCrossings {
                if first > lower { end = Swift.min(end, first) }
                if second > lower { end = Swift.min(end, second) }
            }
            if let beamAngles {
                end = Swift.min(end, nextCrossing(beamAngles.crossing))
                end = Swift.min(end, nextCrossing(beamAngles.startFade))
                end = Swift.min(end, nextCrossing(beamAngles.endFade))
            }
            let center = (lower + end) * 0.5
            let halfWidth = (end - lower) * 0.5
            let offset = halfWidth * sqrt(3.0 / 5.0)
            current = end..<current.upperBound
            node = .middle(center: center, halfWidth: halfWidth, right: center + offset)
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
