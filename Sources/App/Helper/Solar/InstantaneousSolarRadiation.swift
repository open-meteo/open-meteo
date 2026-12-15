import Foundation

extension Zensun {
    /// Convert one spatial field of instantaneous radiation to the preceding interval's mean.
    /// `previous` contains the KT returned by the preceding call and its actual timestamp.
    /// Returns KT for the next call, reusing it at sunset/low sun and clearing it for fully dark intervals or
    /// missing input. Unavailable KT is NaN.
    /// `dtSeconds` is the averaging interval; the previous sample may have a different time gap.
    /// KT is the clearness index relative to extraterrestrial horizontal radiation, consistent
    /// with the other solar interpolation routines. Blend linearly from current KT at 3°
    /// to cached KT at 1°, retaining the blended KT for the next step.
    /// Without usable history, use current KT above 1°; at or below 1°, leave values unscaled. Missing values stay missing.
    public static func instantaneousSolarRadiationToBackwardsAverage(
        data: inout [Float], previous: (time: Timestamp, clearnessIndex: [Float])?, grid: any Gridable,
        time: Timestamp, dtSeconds: Int
    ) -> [Float] {
        precondition(dtSeconds > 0 && data.count == grid.count)
        precondition(previous == nil || previous?.clearnessIndex.count == data.count)
        precondition(previous == nil || previous!.time < time)
        // Solar geometry is shared by the instantaneous value and the interval integral.
        let radius = time.getSunRadius()
        let radiusSquared = radius * radius
        let minimumElevation = sin(Float(1).degreesToRadians)
        let fullWeightElevation = sin(Float(3).degreesToRadians)
        let step = SolarIntegral.Step(time, dtSeconds: dtSeconds)
        var clearnessIndex = [Float](repeating: .nan, count: data.count)
        for i in data.indices {
            guard data[i].isFinite else { continue }
            let (latitude, longitude) = grid.getCoordinates(gridpoint: i)
            let location = SolarIntegral.Location(latitude: latitude, longitude: longitude)
            let solar = SolarIntegral(location: location, step: step)
            let mean = solar.projection().value / step.width / radiusSquared
            guard mean > 0 else {
                data[i] = 0
                continue
            }
            let instantaneousElevation = solar.a + solar.b * cos(step.lower - location.longitude)
            if instantaneousElevation > minimumElevation {
                let instant = instantaneousElevation / radiusSquared
                let currentKt = max(data[i], 0) / (instant * solarConstant)
                if instantaneousElevation < fullWeightElevation, let previous, previous.clearnessIndex[i].isFinite {
                    let elevation = asin(instantaneousElevation).radiansToDegrees
                    let weight = (elevation - 1) / 2
                    clearnessIndex[i] = weight * currentKt + (1 - weight) * max(previous.clearnessIndex[i], 0)
                } else {
                    clearnessIndex[i] = currentKt
                }
                data[i] = clearnessIndex[i] * solarConstant * mean
            } else if let previous, previous.clearnessIndex[i].isFinite {
                clearnessIndex[i] = max(previous.clearnessIndex[i], 0)
                data[i] = clearnessIndex[i] * solarConstant * mean
            } else {
                data[i] = max(data[i], 0)
            }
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
                 time: Timestamp, dtSeconds: Int) -> [Float] {
        let key = Key(variable: variable, member: member)
        var converted = data
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &converted,
            previous: history[key], grid: grid, time: time, dtSeconds: dtSeconds)
        history[key] = (time, kt)
        return converted
    }
}
