import Foundation
import OmFileFormat

/**
 Group all probabilities variables for all domains in one enum
 */
enum ProbabilityVariable: String, SingleCaseStringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case precipitation_probability
}

/**
 Create readers for various models
 */
enum ProbabilityReader {
    /// Read probabilities from GFS ensemble models 0.25° and 0.5°
    static func makeGfsReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReaderMixerSameVariableType<GenericReader>? {
        let readers: [GenericReader] = try await [GfsDomain.gfs05_ens, .gfs025_ens].asyncCompactMap { domain in
            do {
                return try await GenericReader(domain: domain, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
            } catch ForecastApiError.modelRunUnavailable {
                return nil
            }
        }
        return readers.isEmpty ? nil : GenericReaderMixerSameVariableType(reader: readers)
    }

    /// Notes: Does not use ICON-D2, because it has fewer members. It need some kind of mixing
    static func makeIconReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> SupplementalReader {
        // EPS ingestion has moved to native storage, independently of the deterministic cutover.
        let domains = try await [
            (IconDomains.iconEps, IconNativeDomains.iconEpsNative),
            (IconDomains.iconEuEps, IconNativeDomains.iconEuEpsNative)
        ].asyncFlatMap { legacy, native -> [any GenericDomain] in
            do {
                return [legacy, try await native.load()]
            } catch IconNativeDomainError.missingGridArtifact {
                // Best-match queries must also work without synchronized native EPS grids.
                return [legacy]
            }
        }
        let readers = try await domains.asyncCompactMap { domain in
            do {
                return try await domain.makeHourlyReader(schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
            } catch ForecastApiError.modelRunUnavailable {
                return nil
            }
        }
        return SupplementalReader(reader: readers)
    }

    /// Reader for probabilities based on NCEP NBM
    static func makeNbmReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReader? {
        do {
            return try await GenericReader(domain: NbmDomain.nbm_conus, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
        } catch ForecastApiError.modelRunUnavailable {
            return nil
        }
    }

    /// Reader for probabilities based on MeteoFrance ARPEGE Europe 0.1°
//    static func makeMeteoFranceEuropeReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReader? {
//        return try await GenericReader(domain: MeteoFranceDomain.arpege_europe_probabilities, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
//    }

    /// Reader for probabilities based on AIGEFS
    static func makeAigefsReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReader? {
        return try await GenericReader(domain: GfsGraphCastDomain.aigfs025, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
    }

    /// Reader for probabilities based on BOM ACCESS GLOBAL ENSEMBLE
    static func makeBomReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReader {
        guard let reader = try await GenericReader(domain: BomDomain.access_global_ensemble, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options) else {
            throw ModelError.domainInitFailed(domain: BomDomain.access_global_ensemble.rawValue)
        }
        return reader
    }

    /// Reader for probabilities based on IFS0.25 ensemble
    static func makeEcmwfReader(lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> GenericReader? {
        do {
            return try await GenericReader(domain: EcmwfDomain.ifs025_ensemble, schema: .probability, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
        } catch ForecastApiError.modelRunUnavailable {
            return nil
        }
    }
}

extension VariablePerMemberStorage {
    /// Calculate precipitation >0.1mm/h probability
    /// `precipitationVariable` is used to filter only precipitation variables
    /// `writer` produces the temporary file handle afterwards
    /// `dtHoursOfCurrentStep` should be set to the correct delta time in hours for this timestep if the step width changes. E.g. 3 to 6 hours after 120h. If no dt switching takes place, just use `domain.dtHours`.
    func calculatePrecipitationProbability(precipitationVariable: V, dtHoursOfCurrentStep: Int, writer: OmSpatialTimestepWriter) async throws {
        // Usefull probs, precip >0.1, >1, clouds <20%, clouds 20-50, 50-80, >80, snowfall eq >0.1, >1.0, wind >20kt, temp <0, temp >25
        // However, more and more probabilities takes up more resources than analysing raw member data
        let handles = self.data.filter({ $0.key.variable == precipitationVariable })
        let nMember = handles.count
        guard nMember > 1, dtHoursOfCurrentStep > 0 else {
            //print("skip nMember=\(nMember), dtHoursOfCurrentStep=\(dtHoursOfCurrentStep)")
            return
        }

        var precipitationProbability01 = [Float](repeating: 0, count: handles.first!.value.data.count)
        let threshold = Float(0.1) * Float(dtHoursOfCurrentStep)
        for (v, data) in handles {
            guard v.variable == precipitationVariable else {
                continue
            }
            for i in data.data.indices {
                if data.data[i] >= threshold {
                    precipitationProbability01[i] += 1
                }
            }
        }
        precipitationProbability01.multiplyAdd(multiply: 100 / Float(nMember), add: 0)
        return try await writer.write(member: 0, variable: ProbabilityVariable.precipitation_probability, data: precipitationProbability01)
    }
}
