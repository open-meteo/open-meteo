import Testing
@testable import App

@Suite struct ItaliaMeteoArpaeRadiationTests {
    /// Shortwave radiation is the sum of direct and diffuse downward radiation. `ASOB_S` is net radiation
    @Test func shortwaveRadiationUsesDownwardFluxes() throws {
        let variables = ItaliaMeteoArpaeVariablesDownload.allCases
        #expect(!variables.contains { $0.rawValue == "ASOB_S" })

        // The downloader processes variables in this order and keeps direct radiation until diffuse radiation is loaded
        let direct = try #require(variables.firstIndex { $0.rawValue == "ASWDIR_S" })
        let diffuse = try #require(variables.firstIndex { $0.rawValue == "ASWDIFD_S" })
        #expect(direct < diffuse)
        #expect(variables[direct].keepInMemory)
        #expect(variables[direct].levels == variables[diffuse].levels)
    }
}
