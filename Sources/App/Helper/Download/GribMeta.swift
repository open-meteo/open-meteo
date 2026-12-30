/// Model-independent GRIB2 product metadata. Codes remain available even when
/// a centre uses local definitions outside the named WMO table entries.
struct GribMeta: Sendable {
    enum Failure: Error, Equatable {
        case invalidSection
        case unsupportedTemplate(UInt16)
        case unsupportedTimeRanges(UInt8)
    }

    // WMO tables 0.0, 4.5, 4.10 and 4.4. Category and number are scoped to
    // the discipline and code table version, so they stay numeric.
    enum Discipline: UInt8 {
        case meteorological = 0, hydrological = 1, landSurface = 2, space = 3
        case oceanographic = 10
    }

    enum SurfaceType: UInt8 {
        case groundOrWater = 1, cloudBase = 2, cloudTop = 3, freezingLevel = 4
        case topOfAtmosphere = 8, entireAtmosphere = 10, mostUnstableParcel = 17
        case isobaric = 100, meanSeaLevel = 101, heightAboveMeanSeaLevel = 102
        case heightAboveGround = 103, sigma = 104, hybrid = 105, depthBelowLand = 106
        case soilLevel = 151, missing = 255
    }

    enum Statistic: UInt8 {
        case average = 0, accumulation = 1, maximum = 2, minimum = 3
        case difference = 4, rootMeanSquare = 5, standardDeviation = 6
    }

    enum TimeUnit: UInt8 {
        case minute = 0, hour = 1, day = 2, month = 3, year = 4
        case threeHours = 10, sixHours = 11, twelveHours = 12, second = 13
    }

    /// GRIB decimal representation preserves fractional depths and pressure
    /// levels. Both the exponent and the scaled value use signed magnitude.
    struct ScaledValue: Equatable, Sendable {
        let scale: UInt8
        let scaledValue: UInt32

        fileprivate init(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
            scale = bytes[offset]
            scaledValue = bytes.loadUnaligned(fromByteOffset: offset + 1, as: UInt32.self).bigEndian
        }

        /// Exact conversion, optionally changing units (e.g. Pa to hPa).
        func integer(decimalPlaces: Int = 0) -> Int? {
            guard scale != .max, scaledValue != .max, (-127...127).contains(decimalPlaces) else { return nil }
            let exponent = (scale < 128 ? Int(scale) : -Int(scale & 127)) + decimalPlaces
            var value = Int(scaledValue & 0x7fff_ffff)
            if value == 0 { return 0 }
            if exponent > 0 {
                for _ in 0..<exponent {
                    guard value.isMultiple(of: 10) else { return nil }
                    value /= 10
                }
            } else if exponent < 0 {
                for _ in exponent..<0 {
                    guard value <= Int.max / 10 else { return nil }
                    value *= 10
                }
            }
            return scaledValue & 0x8000_0000 == 0 ? value : -value
        }
    }

    struct Surface: Equatable, Sendable {
        let code: UInt8
        let value: ScaledValue
        var type: SurfaceType? { SurfaceType(rawValue: code) }

        fileprivate init(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
            code = bytes[offset]
            value = ScaledValue(bytes, at: offset + 1)
        }
    }

    struct TimeOffset: Sendable {
        let unitCode: UInt8
        let value: Int
        var unit: TimeUnit? { TimeUnit(rawValue: unitCode) }

        fileprivate init(_ bytes: UnsafeRawBufferPointer, at offset: Int, signed: Bool) throws {
            unitCode = bytes[offset]
            let raw = bytes.loadUnaligned(fromByteOffset: offset + 1, as: UInt32.self).bigEndian
            guard raw != .max else { throw Failure.invalidSection }
            value = signed && raw & 0x8000_0000 != 0 ? -Int(raw & 0x7fff_ffff) : Int(raw)
        }

        var hours: Int? {
            guard let seconds, seconds.isMultiple(of: 3600) else { return nil }
            return seconds / 3600
        }

        /// Calendar units require a reference date and cannot use a fixed multiplier.
        var seconds: Int? {
            switch unit {
            case .second: return value
            case .minute: return value * 60
            case .hour: return value * 3600
            case .day: return value * 86400
            case .threeHours: return value * 10800
            case .sixHours: return value * 21600
            case .twelveHours: return value * 43200
            default: return nil
            }
        }
    }

    /// WMO table 4.11
    enum TimeIncrement: UInt8 {
        case advancingReferenceTime = 1, advancingForecastTime = 2
        case laterRunSameValidTime = 3, earlierRunSameValidTime = 4
        case floatingSubinterval = 5
    }

    /// Two-sided bounds in WMO table 4.91
    enum IntervalBounds: UInt8 {
        case lowerInclusive = 2, bothInclusive = 7, upperInclusive = 10
    }

    struct Interval: Sendable {
        let statisticCode: UInt8
        let incrementCode: UInt8
        var increment: TimeIncrement? { TimeIncrement(rawValue: incrementCode) }
        let duration: TimeOffset
        var statistic: Statistic? { Statistic(rawValue: statisticCode) }
    }

    struct WavePeriod: Equatable, Sendable {
        let intervalCode: UInt8
        var bounds: IntervalBounds? { IntervalBounds(rawValue: intervalCode) }
        let lower: ScaledValue
        let upper: ScaledValue
    }

    let disciplineCode: UInt8
    var discipline: Discipline? { Discipline(rawValue: disciplineCode) }
    let template: UInt16
    let category: UInt8
    let number: UInt8
    let firstSurface: Surface
    let secondSurface: Surface
    let forecastTime: TimeOffset
    let interval: Interval?
    let wavePeriod: WavePeriod?
    let perturbationNumber: UInt8?

    /// WMO table 4.2 distinguishes geopotential (4) from geopotential height (5).
    var isGeopotential: Bool { discipline == .meteorological && category == 3 && number == 4 }

    /// For increment type 2 the reference time stays fixed while the forecast
    /// time advances. Other increment types require separate time semantics.
    var endHour: Int? {
        guard var seconds = forecastTime.seconds else { return nil }
        if let interval {
            guard interval.increment == .advancingForecastTime, let duration = interval.duration.seconds else { return nil }
            seconds += duration
        }
        return seconds.isMultiple(of: 3600) ? seconds / 3600 : nil
    }

    /// The discipline comes from indicator section 0. Section 4 offsets are
    /// zero-based and include its five-byte length and section-number prefix.
    /// https://codes.ecmwf.int/grib/format/grib2/templates/4/
    init(discipline: UInt8, section: UnsafeRawBufferPointer) throws {
        guard section.count >= 9, section[4] == 4,
              section.loadUnaligned(as: UInt32.self).bigEndian == section.count else { throw Failure.invalidSection }
        disciplineCode = discipline
        template = section.loadUnaligned(fromByteOffset: 7, as: UInt16.self).bigEndian
        let ensemble: Bool
        let hasInterval: Bool
        let shift: Int
        switch template {
        case 0, 1, 8, 11:
            ensemble = template == 1 || template == 11
            hasInterval = template == 8 || template == 11
            shift = 0
        case 103, 104:
            // Period limits insert eleven octets before the generating process.
            ensemble = template == 104
            hasInterval = false
            shift = 11
        default: throw Failure.unsupportedTemplate(template)
        }
        let end = 34 + shift + (ensemble ? 3 : 0)
        guard section.count >= end + (hasInterval ? 24 : 0) else { throw Failure.invalidSection }
        category = section[9]
        number = section[10]
        forecastTime = try TimeOffset(section, at: 17 + shift, signed: true)
        firstSurface = Surface(section, at: 22 + shift)
        secondSurface = Surface(section, at: 28 + shift)
        perturbationNumber = ensemble ? section[35 + shift] : nil
        if hasInterval {
            let count = section[end + 7]
            guard count == 1 else { throw Failure.unsupportedTimeRanges(count) }
            interval = Interval(statisticCode: section[end + 12], incrementCode: section[end + 13],
                                duration: try TimeOffset(section, at: end + 14, signed: false))
        } else {
            interval = nil
        }
        if shift != 0 {
            wavePeriod = WavePeriod(intervalCode: section[11], lower: ScaledValue(section, at: 12), upper: ScaledValue(section, at: 17))
        } else {
            wavePeriod = nil
        }
    }
}
