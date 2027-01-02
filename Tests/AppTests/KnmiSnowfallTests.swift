import Testing
import OmTime
@testable import App

@Suite struct KnmiSnowfallTests {
    /// KNMI lists GRIB code 201 as graupel: https://www.knmidata.nl/open-data/harmonie
    @Test(arguments: [184, 201]) func snowAndGraupelAreSnowfall(indicatorOfParameter: Int) {
        let variable = KnmiDownload().getVariable(shortName: "unknown", levelStr: "0", parameterName: "\(indicatorOfParameter)", typeOfLevel: "heightAboveGround", indicatorOfParameter: indicatorOfParameter)
        #expect(variable as? KnmiSurfaceVariable == .snowfall_water_equivalent)
    }

    @Test func snowfallIncludesGraupelOfTheSameTimestep() async {
        let storage = VariablePerMemberStorage<KnmiDownload.KnmiVariableTemporary>()
        let first = Timestamp(2026, 1, 1, 1)
        let second = Timestamp(2026, 1, 1, 2)

        // Messages arrive in mixed order
        await storage.set(variable: .graupel, timestamp: second, member: 0, data: Array2D(data: [2, 0.5], nx: 2, ny: 1))
        await storage.set(variable: .snow, timestamp: first, member: 0, data: Array2D(data: [1, 0], nx: 2, ny: 1))
        #expect(await storage.sumSnowAndGraupelRemovingBoth(timestamp: first, member: 0) == nil)
        #expect(await storage.sumSnowAndGraupelRemovingBoth(timestamp: second, member: 0) == nil)

        await storage.set(variable: .snow, timestamp: second, member: 0, data: Array2D(data: [3, 0.25], nx: 2, ny: 1))
        #expect(await storage.sumSnowAndGraupelRemovingBoth(timestamp: second, member: 0)?.data == [5, 0.75])
        #expect(await storage.data.count == 1)
    }
}
