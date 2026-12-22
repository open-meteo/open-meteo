import Foundation
import Testing
@testable import App

@Suite struct ReadPathKeyTests {
    @Test func stringEnumsHashByCaseIndex() {
        // Exercise the Hashable witness used by dictionaries, including a non-CaseIterable enum.
        func hash<T: Hashable>(_ value: T) -> Int {
            var hasher = Hasher()
            value.hash(into: &hasher)
            return hasher.finalize()
        }
        #expect(hash(ProbabilityVariable.precipitation_probability) == hash(UInt8(0)))
        #expect(hash(GfsSurfaceField.temperature_100m) == hash(UInt8(2)))
        #expect(hash(ForecastSurfaceVariable.cloud_cover_mid_p75) == hash(UInt16(256)))
        #expect((1...2).contains(MemoryLayout<DomainRegistry>.size))
        for (index, domain) in DomainRegistry.allCases.enumerated() {
            let expected = MemoryLayout<DomainRegistry>.size == 1 ? hash(UInt8(index)) : hash(UInt16(index))
            #expect(hash(domain) == expected)
            #expect(DomainRegistry(rawValue: domain.rawValue) == domain)
        }
        #expect(DomainRegistry.dwd_icon != DomainRegistry.dwd_icon_eu)
        #expect(Set(DomainRegistry.allCases).count == DomainRegistry.allCases.count)
    }

    @Test func seasonalVariablesWithSameCaseIndexStayDistinct() {
        let surface = EcmwfSeasVariableAny(variable: EcmwfSeasVariableSingleLevel.temperature_2m)
        let upper = EcmwfSeasVariableAny(variable: EcmwfSeasVariableUpperLevel.temperature_1000hPa)
        #expect(surface != upper)
        #expect(Set([surface, upper, surface]).count == 2)
    }

    @Test func hourlyRangesMatchExpectedHashInputs() {
        let start = Timestamp(2026, 12, 16)
        let cases: [(hour: Int, duration: Int, expected: UInt)] = [
            // The first two ranges collided with the original multiplier of 31.
            (0, 48, 0x8b9c_1f41_ea08_d430),
            (31, 16, 0x9f7c_5eb3_e299_a0d0),
            (0, 1, 0x31c7_c52e_8c4e_5c80),
            (1, 1, 0x1de7_85bc_93bf_51e0),
            (0, 24, 0x68a2_11f1_3773_24b0),
            (24, 24, 0x8b9c_1f41_ea0a_25b0),
            (0, 168, 0x3a7e_61d5_66f5_41b0),
            (12, 72, 0xc013_333a_f5ea_0430),
            (120, 48, 0x3a7e_61d5_66fb_d930),
            (167, 168, 0x4334_fe7c_41a5_5350)
        ]
        for (hour, duration, expected) in cases {
            let range = TimerangeDt(start: start.add(hour * 3600), nTime: duration, dtSeconds: 3600)
            #expect(UInt(bitPattern: range.toSettings().hashInput) == expected)
        }
    }

    @Test func timerangeSettingsKeysStayDistinct() {
        let start = Timestamp(2026, 12, 16)
        var keys = [TimerangeDtAndSettings]()
        for nTime in [24, 48] {
            for dt in [900, 3600] {
                for member in 0..<3 {
                    for ensemble in [EnsembleSelection.none, .all(3)] {
                        for previousDay in 0..<3 {
                            keys.append(TimerangeDtAndSettings(time: TimerangeDt(start: start, nTime: nTime, dtSeconds: dt), ensembleMember: member, ensemble: ensemble, previousDay: previousDay))
                        }
                    }
                }
            }
        }
        var table = [TimerangeDtAndSettings: Int]()
        for (i, key) in keys.enumerated() {
            table[key] = i
        }
        #expect(table.count == keys.count)
        for (i, key) in keys.enumerated() {
            #expect(table[key] == i)
            // A rebuilt key is equal and hashes equally
            let copy = TimerangeDtAndSettings(time: key.time, ensembleMember: key.ensembleMember, ensemble: key.ensemble, previousDay: key.previousDay)
            #expect(copy == key)
            #expect(copy.hashValue == key.hashValue)
        }
    }
}
