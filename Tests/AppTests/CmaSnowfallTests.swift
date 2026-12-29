import Testing
@testable import App

@Suite struct CmaSnowfallTests {
    /// 5 mm of water that falls entirely as snow is 3.5 cm of snow
    @Test func snowfallIsConvertedFromWaterEquivalent() throws {
        let fma = try #require(CmaSurfaceVariable.snowfall.multiplyAdd)
        var snowfall: [Float] = [0, 0.001, 0.005]
        snowfall.multiplyAdd(multiply: fma.multiply, add: fma.add)
        for (value, expected) in zip(snowfall, [Float(0), 0.7, 3.5]) {
            #expect(abs(value - expected) < 0.0001)
        }
    }
}
