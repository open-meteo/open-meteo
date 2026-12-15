import Foundation

/// Solar position calculations based on zensun
/// See https://gist.github.com/sangholee1990/eb3d997a9b28ace2dbcab6a45fd7c178#file-visualization_using_sun_position-pro-L306
/// Revised using NREL Solar Posiition Altorithm SPA
public enum Zensun {
    /// Watt per square meter
    public static let solarConstant = Float(1367.7)

    /// Lookup table for sun declination and equation of time
    public static let sunPosition = SolarPositonFastLookup()
    
    /// Solar longitude increases from the endpoint back to the beginning of the step.
    /// The horizontal projection is a + b * cos(solarLongitude - longitude).
    struct SolarIntegral {
        let cosColatitude, cosSun, b, longitude, lower, upper: Float
        var a: Float { cosColatitude * cosSun }

        /// Meinel and Haurwitz already include atmospheric attenuation. Their
        /// scale can exceed the solar constant even for a physically valid flux.
        @inlinable static func clearnessIndex(_ value: Float, factor: Float) -> Float {
            guard factor > 5 / Zensun.solarConstant else { return .nan }
            return value / factor
        }

        /// Extraterrestrial horizontal irradiance averaged over the full interval.
        /// The denominator includes the squared Earth–Sun distance and step width.
        @inline(__always) func horizontalLimit(denominator: Float) -> Float {
            projection().value / denominator * Zensun.solarConstant
        }

        /// Build the quadratic Bézier control points once per source interval.
        @inlinable static func clearnessSpline(previous: Float, current: Float, next: Float) -> (start: Float, control: Float, end: Float) {
            let b = current.isFinite ? current : previous.isFinite ? previous : next.isFinite ? next : 0
            let a = previous.isFinite ? previous : b
            let c = next.isFinite ? next : b
            return ((a + b) * 0.5, b, (b + c) * 0.5)
        }

        @inlinable static func splineInterpolateCentered(_ spline: (start: Float, control: Float, end: Float), fraction: Float) -> Float {
            let t = max(0, min(1, fraction))
            let u = 1 - t
            return u * u * spline.start + 2 * u * t * spline.control + t * t * spline.end
        }

        /// Integrated Meinel direct radiation or Haurwitz global radiation.
        @inline(__always) func clearSkyIntegral(direct: Bool, minimumProjection: Float = 0) -> Float {
            let (first, second) = daylight(minimumProjection: minimumProjection)
            if direct { return directIntegral(first) + directIntegral(second) }
            return clearSkyIntegral(first) + clearSkyIntegral(second)
        }

        /// Use the same horizontal profile at acquisition time and in the integral.
        @inline(__always) static func clearSkyProfile(mu: Float, direct: Bool) -> Float {
            if direct { return Float(directHorizontalProfile(Double(mu))) }
            return mu < 0.005 ? 0 : mu * exp(-0.057 / mu)
        }

        /// Reuse the site geometry across timestamps.
        struct Location {
            let cosColatitude, sinColatitude, longitude: Float

            init(latitude: Float, longitude: Float) {
                let colatitude = (90 - latitude).degreesToRadians
                cosColatitude = cos(colatitude)
                sinColatitude = sin(colatitude)
                self.longitude = longitude.degreesToRadians
            }

            @inline(__always) func clearSkyFactor(at timestamp: Timestamp, dtSeconds: Int, direct: Bool) -> Float {
                let step = Step(timestamp, dtSeconds: dtSeconds)
                let solar = SolarIntegral(location: self, step: step)
                let radius = timestamp.getSunRadius()
                return solar.clearSkyIntegral(direct: direct) / (radius * radius * step.width)
            }
        }

        /// Reuse the solar geometry across grid points.
        struct Step {
            let cosSun, sinSun, lower, upper, equationOfTime: Float
            var width: Float { upper - lower }

            init(_ timestamp: Timestamp, dtSeconds: Int) {
                let colatitude = (90 - timestamp.getSunDeclination()).degreesToRadians
                cosSun = cos(colatitude)
                sinSun = sin(colatitude)
                equationOfTime = timestamp.getSunEquationOfTime()
                let hour = timestamp.hourWithFraction
                lower = (-15 * (hour - 12 + equationOfTime)).degreesToRadians
                upper = (-15 * (hour - Float(dtSeconds) / 3600 - 12 + equationOfTime)).degreesToRadians
            }
        }

        init(location: Location, step: Step) {
            cosColatitude = location.cosColatitude
            cosSun = step.cosSun
            b = max(0, location.sinColatitude * step.sinSun)
            lower = step.lower
            upper = step.upper
            var center = location.longitude
            if center < lower - .pi { center += 2 * .pi }
            if center > lower + .pi { center -= 2 * .pi }
            self.longitude = center
        }

        /// A step of up to one day can contain two sunlit intervals separated
        /// by a short night. During polar day the entire step stays sunlit.
        @inline(__always)
        private func daylight(minimumProjection: Float = 0) -> (first: Range<Float>?, second: Range<Float>?) {
            // Solve a + b cos(hour angle) > sin(minimum solar elevation).
            let threshold = minimumProjection - a
            guard threshold < b else { return (nil, nil) }
            if threshold <= -b { return (lower..<upper, nil) }
            let limit = acos(threshold / b)
            let lo = max(lower, longitude - limit)
            let hi = min(upper, longitude + limit)
            let first = hi > lo ? lo..<hi : nil
            let next = longitude + 2 * Float.pi
            let start = max(lower, next - limit)
            let end = min(upper, next + limit)
            return (first, end > start ? start..<end : nil)
        }

        @inline(__always)
        func projection(minimumProjection: Float = 0) -> (value: Float, width: Float) {
            let (first, second) = daylight(minimumProjection: minimumProjection)
            let current = projectionIntegral(first)
            guard let second else { return current }
            let next = projectionIntegral(second)
            return (current.value + next.value, current.width + next.width)
        }

        private func projectionIntegral(_ interval: Range<Float>?) -> (value: Float, width: Float) {
            guard let interval else { return (0, 0) }
            let lo = interval.lowerBound
            let hi = interval.upperBound
            let left = b * sin(hi - longitude) + hi * cosColatitude * cosSun
            let right = b * sin(lo - longitude) + lo * cosColatitude * cosSun
            return (max(0, left - right), hi - lo)
        }

        var instantFactor: Float {
            guard a + b > 0 else { return 0 }
            let instant = a + b * cos(lower - longitude)
            guard instant > 0 else { return 0 }
            let mean = projection().value / (upper - lower)
            return mean > 0 ? instant / mean : 0
        }

        /// The endpoint lies halfway between the two hourly Haurwitz-normalized means.
        /// Only fully sunlit hours contribute to their neighbours.
        func instantShortwave(_ mean: Float, at timestamp: Timestamp, hourly: Bool, nextScale: inout Float?) -> Float {
            let following = nextScale
            nextScale = nil
            guard mean.isFinite else { return .nan }
            let mu = a + b * cos(lower - longitude)
            let endpoint = Self.clearSkyProfile(mu: mu, direct: false)
            guard endpoint > 0 else { return 0 }
            let profile = clearSkyIntegral(direct: false) / (upper - lower)
            guard profile > 0 else { return 0 }
            var scale = max(mean, 0) / profile
            if profile <= 5 / Zensun.solarConstant {
                // A rounded sunrise mean divided by a tiny profile can produce a spike.
                // Limit amplification using the next reliable hour and the horizontal
                // extraterrestrial irradiance. Leave a declining sunset profile alone.
                guard endpoint > profile else { return scale * endpoint }
                if let following { scale = min(scale, following) }
                let radius = timestamp.getSunRadius()
                return min(scale * endpoint, mu * Zensun.solarConstant / (radius * radius))
            }
            if hourly && a + b * cos(upper - longitude) > 0 {
                nextScale = scale
                if let following { scale = (scale + following) * 0.5 }
            }
            return scale * endpoint
        }

        // A small low-sun measurement can imply an unrealistically large beam.
        // Bound its scale by the extraterrestrial horizontal energy over the same interval.
        @inline(__always) func boundedBeamScale(_ scale: Float, meanProfile: Float, minimumProjection: Float = 0) -> Float {
            guard scale > 1 else { return scale }
            let maximum = projection(minimumProjection: minimumProjection).value / (upper - lower)
            return min(scale, maximum / meanProfile)
        }

        private func directIntegral(_ interval: Range<Float>?) -> Float {
            guard let interval else { return 0 }
            let center = (interval.lowerBound + interval.upperBound) * 0.5 - longitude
            let halfWidth = (interval.upperBound - interval.lowerBound) * 0.5
            let offset = halfWidth * 0.77459667
            let left = directHorizontalProfile(Double(a + b * cos(center - offset)))
            let middle = directHorizontalProfile(Double(a + b * cos(center)))
            let right = directHorizontalProfile(Double(a + b * cos(center + offset)))
            return halfWidth * Float((5 * (left + right) + 8 * middle) / 9)
        }

        // Three-point Gauss-Legendre integration of the Haurwitz profile.
        private func clearSkyIntegral(_ interval: Range<Float>?) -> Float {
            guard let interval else { return 0 }
            let center = (interval.lowerBound + interval.upperBound) * 0.5
            let halfWidth = (interval.upperBound - interval.lowerBound) * 0.5
            let offset = halfWidth * 0.77459667
            return halfWidth * ((5 / 9) * (haurwitz(center - offset) + haurwitz(center + offset)) + (8 / 9) * haurwitz(center))
        }

        private func haurwitz(_ angle: Float) -> Float {
            Self.clearSkyProfile(mu: a + b * cos(angle - longitude), direct: false)
        }
    }

    /// Mean clear-sky factor using Meinel for direct radiation and Haurwitz for shortwave.
    /// Integrate over daylight and divide by the full step width and squared Earth–Sun distance.
    public static func calculateClearSkyRadiationBackwardsAveraged(grid: any Gridable, locationRange: some RandomAccessCollection<Int>, timerange: TimerangeDt, direct: Bool = false) -> Array2DFastTime {
        if locationRange.count == 1, let point = locationRange.first {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            let data = timerange.map { timestamp in
                location.clearSkyFactor(at: timestamp, dtSeconds: timerange.dtSeconds, direct: direct)
            }
            return Array2DFastTime(data: data, nLocations: 1, nTime: timerange.count)
        }

        var out = Array2DFastTime(nLocations: locationRange.count, nTime: timerange.count)
        guard !locationRange.isEmpty, timerange.count > 0 else { return out }
        let steps = timerange.map { timestamp in
            let step = SolarIntegral.Step(timestamp, dtSeconds: timerange.dtSeconds)
            let radius = timestamp.getSunRadius()
            return (step: step, scale: radius * radius * step.width)
        }
        for (i, point) in locationRange.enumerated() {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            for (t, geometry) in steps.enumerated() {
                let solar = SolarIntegral(location: location, step: geometry.step)
                out[i, t] = solar.clearSkyIntegral(direct: direct) / geometry.scale
            }
        }
        return out
    }

    /// Mean extraterrestrial solar factor over the full interval, including darkness.
    public static func calculateRadiationBackwardsAveraged(grid: any Gridable, locationRange: some RandomAccessCollection<Int>, timerange: TimerangeDt) -> Array2DFastTime {
        if locationRange.count == 1, let point = locationRange.first {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            let data = timerange.map { timestamp in
                let step = SolarIntegral.Step(timestamp, dtSeconds: timerange.dtSeconds)
                let solar = SolarIntegral(location: location, step: step)
                let radius = timestamp.getSunRadius()
                return solar.projection().value / step.width / (radius * radius)
            }
            return Array2DFastTime(data: data, nLocations: 1, nTime: timerange.count)
        }

        var out = Array2DFastTime(nLocations: locationRange.count, nTime: timerange.count)
        guard !locationRange.isEmpty, timerange.count > 0 else { return out }
        let steps = timerange.map { timestamp in
            let step = SolarIntegral.Step(timestamp, dtSeconds: timerange.dtSeconds)
            let radius = timestamp.getSunRadius()
            return (step: step, scale: radius * radius)
        }
        for (i, point) in locationRange.enumerated() {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            for (t, geometry) in steps.enumerated() {
                let solar = SolarIntegral(location: location, step: geometry.step)
                out[i, t] = solar.projection().value / geometry.step.width / geometry.scale
            }
        }
        return out
    }

    /// Calculate a 2d (space and time) solar factor field for interpolation to hourly data. Data is time oriented!
    /// To get zenith angle, use `acos`
    /// Only considers sun elevation during sunlight!
    public static func calculateSunElevationBackwards(grid: any Gridable, timerange: TimerangeDt, yrange: Range<Int>? = nil) -> Array2DFastTime {
        let yrange = yrange ?? 0..<grid.ny
        let locations = (yrange.lowerBound * grid.nx)..<(yrange.upperBound * grid.nx)
        if locations.count == 1, let point = locations.first {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            let data = timerange.map { timestamp in
                let step = SolarIntegral.Step(timestamp, dtSeconds: timerange.dtSeconds)
                let solar = SolarIntegral(location: location, step: step)
                let daylight = solar.projection()
                return daylight.value / max(0.001, daylight.width)
            }
            return Array2DFastTime(data: data, nLocations: 1, nTime: timerange.count)
        }

        var out = Array2DFastTime(nLocations: locations.count, nTime: timerange.count)
        guard !locations.isEmpty, timerange.count > 0 else { return out }
        let steps = timerange.map { SolarIntegral.Step($0, dtSeconds: timerange.dtSeconds) }
        for (i, point) in locations.enumerated() {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            for (t, geometry) in steps.enumerated() {
                let daylight = SolarIntegral(location: location, step: geometry).projection()
                out[i, t] = daylight.value / max(0.001, daylight.width)
            }
        }
        return out
    }

    /*public static func calculateZenithInstant(lat: Float, lon: Float, time: Timestamp) -> Float {
        let decang = time.getSunDeclination()
        let eqtime = time.getSunEquationOfTime()

        let latsun=decang
        let ut = time.hourWithFraction
        let t1 = (90-latsun).degreesToRadians
        
        let lonsun = -15.0*(ut-12.0+eqtime)
        let p1 = lonsun.degreesToRadians
        

        let t0 = (90-lat).degreesToRadians
        let p0 = lon.degreesToRadians
        /// sun elevation (`zz = sin(alpha)`)
        let zz = cos(t0)*cos(t1)+sin(t0)*sin(t1)*cos(p1-p0)
        return acos(zz).radiansToDegrees
    }*/

    /// Calculate a 2d (space and time) solar factor field for interpolation to hourly data. Data is space oriented!
    public static func calculateRadiationInstant(grid: any Gridable, timerange: TimerangeDt, yrange: Range<Int>? = nil) -> [Float] {
        var out = [Float]()
        let yrange = yrange ?? 0..<grid.ny
        out.reserveCapacity(yrange.count * grid.nx * timerange.count)

        for timestamp in timerange {
            let rsun = timestamp.getSunRadius()
            let rsun_square = rsun * rsun

            let decang = timestamp.getSunDeclination()
            let eqtime = timestamp.getSunEquationOfTime()

            let latsun = decang
            let ut = timestamp.hourWithFraction
            let t1 = (90 - latsun).degreesToRadians

            let lonsun = -15.0 * (ut - 12.0 + eqtime)
            let p1 = lonsun.degreesToRadians

            for indexY in yrange {
                for indexX in 0..<grid.nx {
                    let (lat, lon) = grid.getCoordinates(gridpoint: indexY * grid.nx + indexX)

                    let t0 = (90 - lat).degreesToRadians
                    let p0 = lon.degreesToRadians
                    /// sun elevation (`zz = sin(alpha)`)
                    let zz = cos(t0) * cos(t1) + sin(t0) * sin(t1) * cos(p1 - p0)
                    let solfac = zz / rsun_square
                    out.append(solfac)
                }
            }
        }
        return out
    }

    /// Watt per square meter
    public static func extraTerrestrialRadiationBackwards(latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        // compute hourly mean radiation flux
        return Zensun.calculateRadiationBackwardsAveraged(grid: RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1), locationRange: 0..<1, timerange: timerange).data.map {
            $0 * solarConstant
        }
    }

    public static func extraTerrestrialRadiationInstant(latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        // compute hourly mean radiation flux
        return Zensun.calculateRadiationInstant(grid: RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1), timerange: timerange).map {
            max($0 * solarConstant, 0)
        }
    }

    /// 2d field. Calculate scaling factor from backwards to instant radiation factor
    public static func backwardsAveragedToInstantFactor(grid: any Gridable, locationRange: Range<Int>, timerange: TimerangeDt) -> Array2DFastTime {
        if locationRange.count == 1, let point = locationRange.first {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let data = backwardsAveragedToInstantFactor(time: timerange, latitude: lat, longitude: lon)
            return Array2DFastTime(data: data, nLocations: 1, nTime: timerange.count)
        }

        var out = Array2DFastTime(nLocations: locationRange.count, nTime: timerange.count)
        guard !locationRange.isEmpty, timerange.count > 0 else { return out }
        let steps = timerange.map { SolarIntegral.Step($0, dtSeconds: timerange.dtSeconds) }
        for (i, point) in locationRange.enumerated() {
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let location = SolarIntegral.Location(latitude: lat, longitude: lon)
            for (t, geometry) in steps.enumerated() {
                out[i, t] = SolarIntegral(location: location, step: geometry).instantFactor
            }
        }
        return out
    }

    /// Assumes data is an instantaneous satellite solar radiation which is converted to backwards averaged solar radiation.
    /// Corrects for scan time difference for each location. With EUMETSAT this is around 10 to 15 minutes in Europe.
    /// Corrects for missing averages radiation values at sunset assuming the cloudiness index `kt` from the previous step. This only works for `t>0` timesteps
    ///
    /// Used for SARAH-3 shortwave and direct radiation and processes 24 hours at once.
    /// The scan time differences are particular annoying. Probably most users of satellite radiation completely ignore them.
    /// `sunDeclinationCutOffDegrees` is the minimum solar elevation (1° for SARAH-3).
    public static func instantaneousSolarRadiationToBackwardsAverages(timeOrientedData data: inout [Float], grid: any Gridable, locationRange: Range<Int>, timerange: TimerangeDt, sunDeclinationCutOffDegrees: Float, scanTimeDifferenceHours: [Double], direct: Bool = false) {
        let steps = timerange.map { SolarIntegral.Step($0, dtSeconds: timerange.dtSeconds) }
        let irradiance = timerange.map { time in
            let radius = time.getSunRadius()
            return solarConstant / (radius * radius)
        }

        let minimumProjection = sin(sunDeclinationCutOffDegrees.degreesToRadians)
        let minimumScanProjection = max(minimumProjection, 5 / solarConstant)

        for (i, gridpoint) in locationRange.enumerated() {
            guard !scanTimeDifferenceHours[i].isNaN else { continue }
            let scanOffset = Int(scanTimeDifferenceHours[i] * 3600)
            let (latitude, longitude) = grid.getCoordinates(gridpoint: gridpoint)
            let location = SolarIntegral.Location(latitude: latitude, longitude: longitude)
            var ktPrevious = Float.nan

            for (t, timestamp) in timerange.enumerated() {
                let pos = i * timerange.count + t
                let step = steps[t]
                let solar = SolarIntegral(location: location, step: step)
                // Normalize over the entire interval, including the time below the cutoff.
                let mean = solar.clearSkyIntegral(direct: direct, minimumProjection: minimumProjection) / step.width
                guard mean > 0 else {
                    data[pos] = 0
                    ktPrevious = .nan
                    continue
                }
                // SARAH can report zero before sunset. Bridge at most one missing scan.
                if (data[pos] == 0 || data[pos].isNaN) && ktPrevious.isFinite {
                    let scale = direct ? solar.boundedBeamScale(ktPrevious, meanProfile: mean, minimumProjection: minimumProjection) : ktPrevious
                    data[pos] = scale * irradiance[t] * mean
                    ktPrevious = .nan
                    continue
                }
                if data[pos].isNaN { continue }
                let utScan = timestamp.add(scanOffset).hourWithFraction
                let p1Scan = (-15 * (utScan - 12 + step.equationOfTime)).degreesToRadians
                let mu = solar.a + solar.b * cos(p1Scan - solar.longitude)
                let instant = SolarIntegral.clearSkyProfile(mu: mu, direct: direct)
                // Avoid amplifying a near-zero retrieval by more than 20 times.
                guard mu > minimumScanProjection, instant > 0, instant >= 0.05 * mean else {
                    data[pos] = 0
                    ktPrevious = .nan
                    continue
                }
                let scale = max(data[pos], 0) / (instant * irradiance[t])
                ktPrevious = direct ? solar.boundedBeamScale(scale, meanProfile: mean, minimumProjection: minimumProjection) : scale
                data[pos] = ktPrevious * irradiance[t] * mean
            }
        }
    }

    /// Independently interpolated fields can cross. Bound the derived component
    /// without changing the stored component's mean or turning missing data into zero.
    @inlinable static func radiationResidual(shortwave: Float, component: Float) -> Float {
        max(shortwave - max(component, 0), 0)
    }

    /// Normalize the clear-sky horizontal profile to each measured interval mean.
    static func calculateInstantShortwaveRadiation(shortwaveRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let location = SolarIntegral.Location(latitude: latitude, longitude: longitude)
        let hourly = timerange.dtSeconds == 3600
        let count = min(timerange.count, shortwaveRadiation.count)
        var result = [Float](repeating: 0, count: count)
        var nextScale: Float?
        for i in (0..<min(count + (hourly ? 1 : 0), shortwaveRadiation.count)).reversed() {
            let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
            let step = SolarIntegral.Step(timestamp, dtSeconds: timerange.dtSeconds)
            let sun = SolarIntegral(location: location, step: step)
            let instant = sun.instantShortwave(shortwaveRadiation[i], at: timestamp, hourly: hourly, nextScale: &nextScale)
            if i < count { result[i] = instant }
        }
        return result
    }

    /// Calculate scaling factor from backwards to instant radiation factor
    public static func backwardsAveragedToInstantFactor(time: TimerangeDt, latitude: Float, longitude: Float) -> [Float] {
        let location = SolarIntegral.Location(latitude: latitude, longitude: longitude)
        return time.map { timestamp in
            let step = SolarIntegral.Step(timestamp, dtSeconds: time.dtSeconds)
            return SolarIntegral(location: location, step: step).instantFactor
        }
    }

    /// Approximate diffuse radiation based on  Razo, Müller Witwer: Ein Modellansatz zur Bestimmung von Direkt-und Diffusanteil der Einstrahlung auf die PV-Modulebene
    /// https://www.researchgate.net/publication/333293000_Ein_Modellansatz_zur_Bestimmung_von_Direkt-und_Diffusanteil_der_Einstrahlung_auf_die_PV-Modulebene
    /// https://www.ise.fraunhofer.de/content/dam/ise/de/documents/publications/conference-paper/36-eupvsec-2019/Guzman_5CV31.pdf
    /// Engerer model could also be interesting: https://github.com/JamieMBright/Engerer2-separation-model/blob/master/Engerer2Separation.py
    public static func calculateDiffuseRadiationBackwards(shortwaveRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1)
        let sunElevation = calculateSunElevationBackwards(grid: grid, timerange: timerange).data
        return zip(shortwaveRadiation, sunElevation).map { ghi, sinAlpha in
            guard ghi > 0 else { return max(ghi, 0) }
            if sinAlpha <= 5 / Zensun.solarConstant {
                // At low solar angles and at night, assume GHI is diffuse
                return ghi
            }
            let exrad = min(sinAlpha * Self.solarConstant, 0.95 * Self.solarConstant)

            /// clearness index [0;1], must be relative to extraterrestrial radiation NOT cleasky
            let kt = ghi / exrad

            let aoi = acos(sinAlpha)

            let c1: Float = 1.58
            let c2: Float = 0.991
            let c3: Float = -5.084
            let c4: Float = -2.11
            let c5: Float = -1.16
            let c6: Float = 2.918
            let c7: Float = 1.307
            let c8: Float = 0.762
            let c9: Float = 0.432
            let c10: Float = 0.718

            let kd = c1 * kt + c2 * aoi + c3 * powf(kt, 2) + c4 * kt * aoi + c5 * powf(aoi, 2) + c6 * powf(kt, 3) + c7 * powf(kt, 2) * aoi + c8 * kt * powf(aoi, 2) + c9 * powf(aoi, 3) + c10

            /// diffuse fraction [0;1]
            /*var kd: Float
            // Reindl-2 model
            switch kt {
            case ...0.3:
                kd = min(1.02 - 0.254 * kt + 0.0123 * sinAlpha, 1)
            case 0.3 ..< 0.78:
                kd = max(min(1.4 - 1.749 * kt + 0.177 * sinAlpha, 0.97), 0.1)
            default: // >= 0.78
                kd = max(0.486 * kt - 0.182 * sinAlpha, 0.1)
            }*/

            return min(max(kd * ghi, 0), ghi)
        }
    }
}

extension Timestamp {
    /// Second of year, assuming average of 365.25 days
    /// Range `0 ..< 364.25 * 86400`
    public var secondInAverageYear: Int {
        ((timeIntervalSince1970 % Self.secondsPerAverageYear) + Self.secondsPerAverageYear) % Self.secondsPerAverageYear
    }

    /// Number of seconds since midnight
    public var secondsSinceMidnight: Int {
        return timeIntervalSince1970 % (24 * 3600)
    }

    /// Seconds per year if a year has 365.25 days
    public static var secondsPerAverageYear: Int {
        31_557_600
    }

    /// E.g. 2.5 for 2:30
    public var hourWithFraction: Float {
        Float(((timeIntervalSince1970 % 86400) + 86400) % 86400) / 3600
    }

    @inlinable public func getSunDeclination() -> Float {
        return Zensun.sunPosition.getDeclination(self)
    }

    /// In  hours
    @inlinable public func getSunEquationOfTime() -> Float {
        return Zensun.sunPosition.getEquationOfTime(self) / 60
    }

    /// Eaarth-Sun distance in AU. 0.983 in january. 1.0167135 in july
    /// https://physics.stackexchange.com/questions/177949/earth-sun-distance-on-a-given-day-of-the-year
    @inlinable public func getSunRadius() -> Float {
        let day = Float(secondInAverageYear) / 86400 - 4 + 1
        return 1 - 0.01672 * cos(((360 / 365.256363) * day).degreesToRadians)
    }
}
