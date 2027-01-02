import Testing
@testable import App

@Suite struct ItaliaMeteoArpaeSnowfallTests {
    /// `SNOW_GSP` does not contain graupel. The downloader adds it once all other precipitation types are in memory
    @Test func graupelIsLoadedBeforeSnowfall() throws {
        let variables = ItaliaMeteoArpaeVariablesDownload.allCases
        let snowfall = try #require(variables.firstIndex { $0.rawValue == "SNOW_GSP" })
        for name in ["GRAU_GSP", "RAIN_GSP", "RAIN_CON", "SNOW_CON", "SNOWLMT"] {
            let index = try #require(variables.firstIndex { $0.rawValue == name })
            #expect(index < snowfall)
            #expect(variables[index].keepInMemory)
        }
    }
}
