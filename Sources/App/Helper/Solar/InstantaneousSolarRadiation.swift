import Foundation

extension Zensun {
    /// Convert one spatial field of instantaneous radiation to the preceding interval's mean.
    /// `previous` contains the KT returned by the preceding call and its actual timestamp.
    /// Returns KT for the next call, reusing it at sunset/low sun and clearing it for fully dark intervals or
    /// missing input. Unavailable KT is NaN.
    /// `dtSeconds` is the averaging interval; the previous sample may have a different time gap.
    /// KT scales the Haurwitz or direct Meinel profile, including Earth–Sun distance.
    /// Blend linearly from current KT at 3°
    /// to cached KT at 1°, retaining the blended KT for the next step.
    /// At or below 1° without history, retain the sample subject to the low-sun clear-sky limit.
    /// Missing values stay missing.
    public static func instantaneousSolarRadiationToBackwardsAverage(
        data: inout [Float], previous: (time: Timestamp, clearnessIndex: [Float])?, grid: any Gridable,
        time: Timestamp, dtSeconds: Int, direct: Bool = false
    ) -> [Float] {
        precondition(dtSeconds > 0 && data.count == grid.count)
        precondition(previous == nil || previous?.clearnessIndex.count == data.count)
        precondition(previous == nil || previous!.time < time)
        // Solar geometry is shared by the instantaneous value and the interval integral.
        let radius = time.getSunRadius()
        let irradiance = solarConstant / (radius * radius)
        let minimumElevation = sin(Float(1).degreesToRadians)
        let fullWeightElevation = sin(Float(3).degreesToRadians)
        // Cached KT is used only below 3°, inside the full low-sun limit.
        let scaleLimit = Float(lowSunTolerance)
        let step = SolarIntegral.Step(time, dtSeconds: dtSeconds)
        var clearnessIndex = [Float](repeating: .nan, count: data.count)
        for i in data.indices {
            guard data[i].isFinite else { continue }
            let (latitude, longitude) = grid.getCoordinates(gridpoint: i)
            let location = SolarIntegral.Location(latitude: latitude, longitude: longitude)
            let solar = SolarIntegral(location: location, step: step)
            let mean = solar.clearSkyIntegral(direct: direct) / step.width
            guard mean > 0 else {
                data[i] = 0
                continue
            }
            let instantaneousElevation = solar.a + solar.b * cos(step.lower - location.longitude)
            if instantaneousElevation > minimumElevation {
                let instant = SolarIntegral.clearSkyProfile(mu: instantaneousElevation, direct: direct)
                // Near sunset a small flux divided by a vanishing clear-sky profile can
                // overwhelm the previous KT. Limit the sample before blending and caching.
                var currentKt = max(data[i], 0) / (instant * irradiance)
                if currentKt > scaleLimit {
                    currentKt = Float(applyLowSunLimit(Double(currentKt), limit: lowSunTolerance, at: Double(instantaneousElevation)))
                }
                if instantaneousElevation < fullWeightElevation, let previous, previous.clearnessIndex[i].isFinite {
                    let elevation = asin(instantaneousElevation).radiansToDegrees
                    let weight = (elevation - 1) / 2
                    clearnessIndex[i] = weight * currentKt + (1 - weight) * min(max(previous.clearnessIndex[i], 0), scaleLimit)
                } else {
                    clearnessIndex[i] = currentKt
                }
            } else if let previous, previous.clearnessIndex[i].isFinite {
                clearnessIndex[i] = min(max(previous.clearnessIndex[i], 0), scaleLimit)
            } else {
                data[i] = min(max(data[i], 0), scaleLimit * irradiance * mean)
                continue
            }
            if direct {
                clearnessIndex[i] = solar.boundedBeamScale(clearnessIndex[i], meanProfile: mean)
            }
            data[i] = clearnessIndex[i] * irradiance * mean
        }
        return clearnessIndex
    }
}

/// One run's latest KT per field/member. Call in chronological order for each key.
/// The history timestamp is independent of the output interval, including across missing steps.
actor InstantaneousSolarRadiationConverter<Variable: Hashable & Sendable> {
    private struct Key: Hashable {
        let variable: Variable
        let member: Int
    }
    private var history = [Key: (time: Timestamp, clearnessIndex: [Float])]()

    func convert(data: [Float], variable: Variable, member: Int, grid: any Gridable,
                 time: Timestamp, dtSeconds: Int, direct: Bool = false) -> [Float] {
        let key = Key(variable: variable, member: member)
        var converted = data
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &converted,
            previous: history[key], grid: grid, time: time, dtSeconds: dtSeconds, direct: direct)
        history[key] = (time, kt)
        return converted
    }
}
