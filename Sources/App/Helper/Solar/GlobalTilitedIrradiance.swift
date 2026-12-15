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
        let site = BeamSite(latitude: latitude, longitude: longitude)
        let width = Double(timerange.dtSeconds) * radians / 240
        let panel = SolarPanel(tilt: Double(tilt) * radians, azimuth: Double(arrayAzimuth) * radians)

        if convertBackwardsToInstant {
            let available = min(directRadiation.count, shortwaveRadiation.count)
            let count = min(timerange.count, available)
            var result = [Float](repeating: 0, count: count)
            var nextTotal: Clearness?
            var nextDirect: Clearness?
            for i in (0..<min(count + 1, available)).reversed() {
                let timestamp = timerange.range.lowerBound.add(i * timerange.dtSeconds)
                let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
                let total = sun.instantHorizontal(shortwaveRadiation[i], direct: false, next: &nextTotal)
                let direct = sun.instantHorizontal(directRadiation[i], direct: true, next: &nextDirect)
                guard i < count else { continue }
                guard total.isFinite && direct.isFinite else {
                    result[i] = .nan
                    continue
                }
                guard sun.mu > 0, total > 0 else { continue }
                let horizontal = min(direct, total)
                // The panel applies the geometric cutoff in irradiance(). Keep
                // any excess above the clear-sky limit in the diffuse component.
                let beam = sun.instantBeam(horizontal, at: sun.mu).beam
                let diffuse = max(total - beam * sun.mu, 0)
                result[i] = Float(panel.irradiance(hourAngle: sun.end, site: site, sun: sun, mu: sun.mu, beam: beam, diffuse: diffuse))
            }
            return result
        }

        return zip(zip(directRadiation, shortwaveRadiation), timerange).map { radiation, timestamp in
            let (direct, total) = radiation
            if direct.isNaN || total.isNaN { return .nan }
            guard total > 0 else { return 0 }

            let sun = SolarBeamInterval(timestamp: timestamp, site: site, width: width)
            let projection = sun.projection
            guard projection > 0 else { return 0 }
            // As for mean DNI, use a constant beam over daylight. Evaluate tracking
            // and panel incidence at each sample and include darkness in the mean.
            let beam = sun.meanBeam(min(max(direct, 0), total), projection: projection).beam
            let diffuseScale = max(Double(total) * width / projection - beam, 0)
            let energy = sun.daylightIntegral(splitAtCutoff: true) { angle in
                let mu = sun.a + sun.b * cos(angle)
                return panel.irradiance(hourAngle: angle, site: site, sun: sun, mu: mu, beam: beam, diffuse: diffuseScale * mu)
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

        func irradiance(hourAngle: Double, site: BeamSite, sun: SolarBeamInterval, mu: Double, beam: Double, diffuse: Double) -> Double {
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
            let incidence = max(0, mu * up + across * alongPanel)

            // Limit low-sun amplification to the same DNI as a two-axis tracker.
            // A horizontal panel still receives the original horizontal beam.
            let moduleDirect = beam * min(incidence, mu / dniCutoff)
            let skyView = (1 + up) / 2
            let reflected = (beam * mu + diffuse) * 0.2 * (1 - skyView)
            return moduleDirect + diffuse * skyView + reflected
        }
    }
}
