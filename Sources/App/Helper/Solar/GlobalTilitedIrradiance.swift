//
//  File.swift
//  
//
//  Created by Patrick Zippenfenig on 17.01.2024.
//

import Foundation

extension Zensun {
    /// Calculate GTI for an array based on tilt and azimuth
    /// Azimuth 0°  south, -90° = east, +90° = west
    /// Tilt should be from 0° horizontal to 90° vertical
    /// Direct and diffuse radiation must be backwards averaged over `time.dtSeconds`
    /// For convenience, if `convertBackwardsToInstant` is set, output is converted to instantaneous values
    public static func calculateTiltedIrradiance(directRadiation: [Float], diffuseRadiation: [Float], tilt: Float, azimuth arrayAzimuth: Float, latitude: Float, longitude: Float, timerange: TimerangeDt, convertBackwardsToInstant: Bool) -> [Float] {
        let shortwave = zip(directRadiation, diffuseRadiation).map(+)
        return calculateTiltedIrradiance(directRadiation: directRadiation, shortwaveRadiation: shortwave, tilt: tilt, azimuth: arrayAzimuth, latitude: latitude, longitude: longitude, timerange: timerange, convertBackwardsToInstant: convertBackwardsToInstant)
    }

    /// Independently interpolated components can exceed the measured shortwave total.
    /// Bound the beam and use the remaining horizontal irradiance as diffuse radiation.
    static func calculateTiltedIrradiance(directRadiation: [Float], shortwaveRadiation: [Float], tilt: Float, azimuth arrayAzimuth: Float, latitude: Float, longitude: Float, timerange: TimerangeDt, convertBackwardsToInstant: Bool) -> [Float] {
        let radians = Double.pi / 180
        let site = SolarSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * radians / 240
        let panel = SolarPanel(tilt: Double(tilt) * radians, azimuth: Double(arrayAzimuth) * radians)

        if convertBackwardsToInstant {
            let count = min(timerange.count, directRadiation.count, shortwaveRadiation.count)
            let available = max(directRadiation.count, shortwaveRadiation.count)
            var result = [Float](repeating: 0, count: count)
            var nextShortwave: ClearnessSample?
            var nextDirect: ClearnessSample?
            for i in (0..<min(count + 1, available)).reversed() {
                let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
                let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
                let weight = sun.interpolationWeight
                let total = sun.instantHorizontalIrradiance(shortwaveRadiation, at: i, direct: false, weight: weight, next: &nextShortwave)
                let direct = sun.instantHorizontalIrradiance(directRadiation, at: i, direct: true, weight: weight, next: &nextDirect)
                guard i < count else { continue }
                guard total.isFinite && direct.isFinite else {
                    result[i] = .nan
                    continue
                }
                guard sun.endCosZenith > 0, total > 0 else { continue }
                // Keep any excess above the clear-sky limit in the diffuse component.
                let beam = sun.instantDNI(min(direct, total))
                let diffuse = max(total - beam * sun.endCosZenith, 0)
                result[i] = Float(panel.irradiance(hourAngle: sun.end, site: site, sun: sun, mu: sun.endCosZenith, dni: beam, diffuse: diffuse))
            }
            return result
        }

        return zip(zip(directRadiation, shortwaveRadiation), timerange).map { radiation, timestamp in
            let (direct, total) = radiation
            if direct.isNaN || total.isNaN { return .nan }
            guard total > 0 else { return 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.daylightProjection.integral
            guard projection > 0 else { return 0 }
            // As for mean DNI, use a constant beam over daylight. Evaluate tracking
            // and panel incidence at each sample and include darkness in the mean.
            let beam = sun.daylightDNI(min(max(direct, 0), total), projection: projection)
            let totalScale = Double(total) * width / projection
            let crossings = beam > 0 ? panel.incidenceCrossings(site: site, sun: sun) : nil
            var energy = 0.0
            for (angle, weight) in sun.daylightSamples(beam: beam, panelCrossings: crossings) {
                let mu = sun.cosZenith(at: angle)
                let limitedDNI = sun.limitedDNI(beam, at: mu)
                let diffuse = max(totalScale - limitedDNI, 0) * mu
                energy += weight * panel.irradiance(hourAngle: angle, site: site, sun: sun, mu: mu, dni: limitedDNI, diffuse: diffuse)
            }
            return Float(energy / width)
        }
    }

    private struct SolarPanel {
        let sinTilt, cosTilt, sinAzimuth, cosAzimuth: Double

        init(tilt: Double, azimuth: Double) {
            sinTilt = sin(tilt)
            cosTilt = cos(tilt)
            sinAzimuth = sin(azimuth)
            cosAzimuth = cos(azimuth)
        }

        /// Split where the sun moves between the front and back of the panel.
        func incidenceCrossings(site: SolarSite, sun: SolarBeamInterval) -> (Double, Double)? {
            guard sinAzimuth.isFinite, sinTilt != 0 else { return nil }
            if sinTilt.isNaN {
                // Tilt tracking changes the panel normal throughout the step.
                let middle = (sun.start + sun.end) * 0.5
                let first = trackingCrossing(from: sun.start, to: middle, site: site, sun: sun)
                let second = trackingCrossing(from: middle, to: sun.end, site: site, sun: sun)
                guard let crossing = first ?? second else { return nil }
                let other = second ?? crossing
                return (min(crossing, other), max(crossing, other))
            }
            // For fixed tilt the signed incidence is offset + cosine * cos(h) + sine * sin(h).
            let south = sinTilt * cosAzimuth
            let offset = sun.sinDeclination * (site.sinLatitude * cosTilt - site.cosLatitude * south)
            let cosine = sun.cosDeclination * (site.cosLatitude * cosTilt + site.sinLatitude * south)
            let sine = sun.cosDeclination * sinTilt * sinAzimuth
            let amplitude = hypot(cosine, sine)
            guard abs(offset) < amplitude else { return nil }
            let phase = atan2(sine, cosine)
            let halfSpan = acos(-offset / amplitude)
            let first = (phase - halfSpan).remainder(dividingBy: 2 * .pi)
            let second = (phase + halfSpan).remainder(dividingBy: 2 * .pi)
            return (min(first, second), max(first, second))
        }

        private func trackingCrossing(from start: Double, to end: Double, site: SolarSite, sun: SolarBeamInterval) -> Double? {
            var lo = start
            var hi = end
            let front = signedIncidence(hourAngle: lo, site: site, sun: sun, mu: max(0, sun.cosZenith(at: lo))) > 0
            guard front != (signedIncidence(hourAngle: hi, site: site, sun: sun, mu: max(0, sun.cosZenith(at: hi))) > 0) else { return nil }
            // Bisect only on a change of sign, down to one second of hour angle.
            while hi - lo > Double.pi / 43200 {
                let mid = (lo + hi) * 0.5
                let incidence = signedIncidence(hourAngle: mid, site: site, sun: sun, mu: max(0, sun.cosZenith(at: mid)))
                if (incidence > 0) == front { lo = mid } else { hi = mid }
            }
            return ((lo + hi) * 0.5).remainder(dividingBy: 2 * .pi)
        }

        private func signedIncidence(hourAngle: Double, site: SolarSite, sun: SolarBeamInterval, mu: Double) -> Double {
            // Local solar direction in west, south and up coordinates. A missing
            // panel angle tracks the sun along that axis.
            let horizontal = sinAzimuth.isNaN || sinTilt.isNaN ? sqrt(max(0, 1 - mu * mu)) : 0
            let alongPanel: Double
            if sinAzimuth.isNaN {
                alongPanel = horizontal
            } else {
                let west = sun.cosDeclination * sin(hourAngle)
                let south = site.sinLatitude * sun.cosDeclination * cos(hourAngle) - site.cosLatitude * sun.sinDeclination
                alongPanel = west * sinAzimuth + south * cosAzimuth
            }
            let up = cosTilt.isNaN ? mu : cosTilt
            let across = sinTilt.isNaN ? horizontal : sinTilt
            return mu * up + across * alongPanel
        }

        func irradiance(hourAngle: Double, site: SolarSite, sun: SolarBeamInterval, mu: Double, dni: Double, diffuse: Double) -> Double {
            let incidence = max(0, signedIncidence(hourAngle: hourAngle, site: site, sun: sun, mu: mu))
            let up = cosTilt.isNaN ? mu : cosTilt
            let skyView = (1 + up) / 2
            let reflected = (dni * mu + diffuse) * 0.2 * (1 - skyView)
            return dni * incidence + diffuse * skyView + reflected
        }
    }
}
