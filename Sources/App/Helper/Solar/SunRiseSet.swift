import Foundation

extension Zensun {
    /// Calculate sun rise and set times
    /// It is assumed the UTC offset has been applied already to `timeRange`. It will be removed in the next step
    public static func calculateSunRiseSet(timeRange: Range<Timestamp>, lat: Float, lon: Float, utcOffsetSeconds: Int) -> (rise: [Timestamp], set: [Timestamp]) {
        var rises = [Timestamp]()
        var sets = [Timestamp]()
        let nDays = (timeRange.upperBound.timeIntervalSince1970 - timeRange.lowerBound.timeIntervalSince1970) / 86400
        rises.reserveCapacity(nDays)
        sets.reserveCapacity(nDays)

        /// Time zones deviating more than 12 hours from local solar time anchor the wrong solar day, see #847.
        /// Shift by whole days to put solar noon into the local day.
        let solarNoonSinceLocalMidnight = Int((12 - lon / 15) * 3600) + utcOffsetSeconds
        let solarDayShift = solarNoonSinceLocalMidnight - solarNoonSinceLocalMidnight.moduloPositive(86400)

        for time in timeRange.stride(dtSeconds: 86400) {
            let utc = time.add(utcOffsetSeconds - solarDayShift)
            switch calculateSunTransit(utcMidnight: utc, lat: lat, lon: lon) {
            case .polarNight:
                rises.append(time)
                sets.append(time)
            case .polarDay:
                rises.append(time)
                sets.append(time.add(24 * 3600))
            case .transit(rise: let rise, set: let set):
                rises.append(utc.add(rise))
                sets.append(utc.add(set))
            }
        }
        assert(rises.count == nDays)
        assert(sets.count == nDays)
        return (rises, sets)
    }

    /// Calculate daylight duration in seconds
    /// Time MUST be 0 UTC, it will add the time to match the noon time based on longitude
    /// The correct time is important to get the correct sun declination at local noon
    public static func calculateDaylightDuration(utcMidnight: Range<Timestamp>, lat: Float, lon: Float) -> [Float] {
        let utcOffsetApproximated = Int((-lon / 15) * 3600)
        return calculateDaylightDuration(localMidnight: utcMidnight.add(utcOffsetApproximated), lat: lat)
    }

    /// Calculate daylight duration. `localMidnight` should be be aligned to 0:00 localtime. E.g. 22 UTC for CEST.
    public static func calculateDaylightDuration(localMidnight: Range<Timestamp>, lat: Float) -> [Float] {
        return localMidnight.stride(dtSeconds: 86400).map { date in
            let t1 = date.add(12 * 3600).getSunDeclination().degreesToRadians
            let alpha = Float(0.83333).degreesToRadians
            let t0 = lat.degreesToRadians
            let arg = -(sin(alpha) + sin(t0) * sin(t1)) / (cos(t0) * cos(t1))
            guard arg <= 1 && arg >= -1 else {
                // polar night or day
                return arg > 1 ? 0 : 24 * 3600
            }
            let dtime = acos(arg) / (Float(15).degreesToRadians)
            return dtime * 2 * 3600
        }
    }

    public enum SunTransit {
        case polarNight
        case polarDay
        /// Seconds after midnight in local time!
        case transit(rise: Int, set: Int)
    }

    /// Cosine of the hour angle between solar noon and sunrise/set. `> 1` polar night, `< -1` polar day.
    @inlinable static func sunTransitHourAngleCosine(latitude: Float, declination: Float) -> Float {
        let alpha = Float(0.83333).degreesToRadians
        let t0 = latitude.degreesToRadians
        let t1 = declination.degreesToRadians
        return -(sin(alpha) + sin(t0) * sin(t1)) / (cos(t0) * cos(t1))
    }

    /// Time MUST be 0 UTC, it will add the time to match the noon time based on longitude
    /// The correct time is important to get the correct sun declination at local noon
    @inlinable static func calculateSunTransit(utcMidnight: Timestamp, lat: Float, lon: Float) -> SunTransit {
        let noon = 12 - lon / 15
        let localMidday = utcMidnight.add(Int(noon * 3600))
        let arg = sunTransitHourAngleCosine(latitude: lat, declination: localMidday.getSunDeclination())

        guard arg <= 1 && arg >= -1 else {
            return arg > 1 ? .polarNight : .polarDay
        }

        let dtime = acos(arg) / (Float(15).degreesToRadians)
        let eqtime = localMidday.getSunEquationOfTime()

        /// Declination and equation of time sampled at noon are up to 12 hours off sunrise/sunset, causing an error
        /// of up to 2 minutes near the polar circles. Re-sampling at the event keeps the error below 30 seconds.
        func refine(approximation: Float, hourAngleSign: Float) -> Float {
            let time = utcMidnight.add(Int(approximation * 3600))
            let arg = sunTransitHourAngleCosine(latitude: lat, declination: time.getSunDeclination())
            guard arg <= 1 && arg >= -1 else {
                return approximation
            }
            return noon + hourAngleSign * acos(arg) / (Float(15).degreesToRadians) - time.getSunEquationOfTime()
        }

        let sunrise = refine(approximation: noon - dtime - eqtime, hourAngleSign: -1)
        let sunset = refine(approximation: noon + dtime - eqtime, hourAngleSign: 1)
        return .transit(rise: Int(sunrise * 3600), set: Int(sunset * 3600))
    }

    /// Calculate if a given timestep has daylight (`1`) or not (`0`) using sun transit calculation
    public static func calculateIsDay(timeRange: TimerangeDt, lat: Float, lon: Float) -> [Float] {
        let universalUtcOffsetSeconds = Int(lon / 15 * 3600)
        var lastCalculatedTransit: (date: Timestamp, transit: SunTransit)?
        return timeRange.map({ time -> Float in
            // As we iteratate over an hourly range, caculate local-time midnight night for the given timestamp
            let localMidnight = time.add(universalUtcOffsetSeconds).floor(toNearest: 24 * 3600).add(-1 * universalUtcOffsetSeconds)

            // calculate new transit if required
            if lastCalculatedTransit?.date != localMidnight {
                lastCalculatedTransit = (localMidnight, calculateSunTransit(utcMidnight: localMidnight, lat: lat, lon: lon))
            }
            guard let lastCalculatedTransit else {
                fatalError("Not possible")
            }
            switch lastCalculatedTransit.transit {
            case .polarNight:
                return 0
            case .polarDay:
                return 1
            case .transit(rise: let rise, set: let set):
                // Compare in local time
                let secondsSinceMidnight = time.add(universalUtcOffsetSeconds).secondsSinceMidnight
                return secondsSinceMidnight > (rise + universalUtcOffsetSeconds) && secondsSinceMidnight < (set + universalUtcOffsetSeconds) ? 1 : 0
            }
        })
    }

    /// Integrate the 60–180 W/m² sunshine transition around the 120 W/m² threshold.
    public static func calculateBackwardsSunshineDuration(directRadiation: [Float], latitude: Float, longitude: Float, timerange: TimerangeDt) -> [Float] {
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let seconds = Double(timerange.dtSeconds)
        let width = SolarBeamInterval.hourAngleWidth(seconds: timerange.dtSeconds)
        return zip(directRadiation, timerange).map { horizontal, timestamp in
            guard horizontal > 0 else { return horizontal.isNaN ? .nan : 0 }
            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.daylightProjection.integral
            guard projection > 0 else { return 0 }
            // Above 180 W/m² the response saturates. Clipping the beam here
            // also splits quadrature where the clear-sky limit reaches 180.
            let beam = min(180, sun.daylightDNI(horizontal, projection: projection))
            guard beam > 60 else { return 0 }
            let onset = sun.cosZenithAtDNILimit(60)
            var sunshine = 0.0
            for (angle, weight) in sun.daylightSamples(beam: beam, minimumProjection: onset) {
                let dni = sun.limitedDNI(beam, at: sun.cosZenith(at: angle))
                sunshine += weight * max(0, dni - 60) / 120
            }
            return Float(seconds * min(1, sunshine / width))
        }
    }
}
