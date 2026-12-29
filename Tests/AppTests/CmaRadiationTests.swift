import Testing
@testable import App

@Suite struct CmaRadiationTests {
    /// Values are from the CMA run 2026-12-29 00Z, forecast hour 3
    @Test func downwardRadiationFromNetAndUpward() throws {
        // Snow in Antarctica (75S 125E), Pacific (5N 160W), Australia (25S 133E)
        let net: [Float] = [1_883_000, 6_081_000, 9_372_000]
        let upward: [Float] = [-5_695_582, -323_582, -1_600_582]
        let expected: [Float] = [701.7, 593.0, 1016.0]

        for variable in [CmaSurfaceVariable.shortwave_radiation, .shortwave_radiation_clear_sky] {
            let fma = try #require(variable.multiplyAdd)
            var downward = CmaRadiationComponent.downward(net: net, upward: upward)
            downward.multiplyAdd(multiply: fma.multiply, add: fma.add)
            for (value, expected) in zip(downward, expected) {
                #expect(abs(value - expected) < 0.1)
            }
        }
    }

    @Test func missingValuesStayMissing() {
        let downward = CmaRadiationComponent.downward(net: [.nan, 1, 0], upward: [-1, .nan, 0])
        #expect(downward[0].isNaN)
        #expect(downward[1].isNaN)
        #expect(downward[2] == 0)
    }

    @Test func mapsGribParameters() {
        func component(_ number: Int, level: String = "surface", discipline: Int = 0, category: Int = 4) -> CmaRadiationComponent? {
            return .init(typeOfLevel: level, discipline: discipline, parameterCategory: category, parameterNumber: number)
        }
        #expect(component(9) == .init(variable: .shortwave_radiation, flux: .net))
        #expect(component(8) == .init(variable: .shortwave_radiation, flux: .upward))
        #expect(component(11) == .init(variable: .shortwave_radiation_clear_sky, flux: .net))
        #expect(component(53) == .init(variable: .shortwave_radiation_clear_sky, flux: .upward))
        // Top of atmosphere, longwave and soil fields use the same numbers
        #expect(component(9, level: "nominalTop") == nil)
        #expect(component(4, category: 5) == nil)
        #expect(component(9, discipline: 2) == nil)
    }
}
