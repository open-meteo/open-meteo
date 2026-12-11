import Foundation
import Testing
@testable import App

@Suite struct ArsoTests {
    @Test func domainConfigurationAndGrid() async throws {
        let domain = ArsoDomain.aladin_slovenia_4km
        #expect(domain.domainRegistry == .arso_aladin_slovenia_4km)
        #expect(domain.domainRegistryStatic == .arso_aladin_slovenia_4km)
        #expect(domain.dtSeconds == 3600)
        #expect(domain.updateIntervalSeconds == 21600)
        #expect(domain.omFileLength == 120)
        #expect(domain.countEnsembleMember == 1)

        let grid = domain.grid
        #expect(grid.nx == 111)
        #expect(grid.ny == 71)
        #expect(grid.count == 111 * 71)

        let sw = grid.getCoordinates(gridpoint: 0)
        let ne = grid.getCoordinates(gridpoint: grid.count - 1)
        #expect(abs(sw.latitude - 44.642) < 0.001)
        #expect(abs(sw.longitude - 11.625) < 0.001)
        #expect(abs(ne.latitude - 47.407) < 0.001)
        #expect(abs(ne.longitude - 17.895) < 0.001)

        // Ljubljana should lie inside the Slovenia ALADIN domain
        #expect(grid.findPoint(lat: 46.0569, lon: 14.5058) != nil)
        // Outside domain should return nil
        #expect(grid.findPoint(lat: 52.52, lon: 13.41) == nil)

        let resolved = try await DomainRegistry.arso_aladin_slovenia_4km.getDomain()
        #expect(resolved?.domainRegistry == .arso_aladin_slovenia_4km)

        let inca = ArsoDomain.inca_slovenia_1km
        #expect(inca.domainRegistry == .arso_inca_slovenia_1km)
        #expect(inca.domainRegistryStatic == nil)
        #expect(inca.dtSeconds == 3600)
        #expect(inca.updateIntervalSeconds == 3600)
        #expect(inca.omFileLength == 48)
        #expect(inca.grid.nx == 401)
        #expect(inca.grid.ny == 301)
        let incaSw = inca.grid.getCoordinates(gridpoint: 0)
        #expect(abs(incaSw.latitude - 44.688) < 0.001)
        #expect(abs(incaSw.longitude - 12.235) < 0.001)
        #expect(inca.grid.findPoint(lat: 46.0569, lon: 14.5058) != nil)
        #expect(inca.grid.findPoint(lat: 52.52, lon: 13.41) == nil)
        #expect(try await DomainRegistry.arso_inca_slovenia_1km.getDomain()?.domainRegistry == .arso_inca_slovenia_1km)

        let inca30 = ArsoDomain.inca_slovenia_1km_30min
        #expect(inca30.domainRegistry == .arso_inca_slovenia_1km_30min)
        #expect(inca30.domainRegistryStatic == nil)
        #expect(inca30.dtSeconds == 1800)
        #expect(inca30.updateIntervalSeconds == 1800)
        #expect(inca30.omFileLength == 96)
        #expect(try await DomainRegistry.arso_inca_slovenia_1km_30min.getDomain()?.domainRegistry == .arso_inca_slovenia_1km_30min)
    }

    @Test func archiveUrlFormatting() {
        let run = Timestamp(2026, 11, 27, 12, 0)
        let domain = ArsoDomain.aladin_slovenia_4km
        #expect(domain.zipFileName(run: run) == "nwp_20261127-1200.zip")
        #expect(domain.zipUrl(run: run) == "https://meteo.arso.gov.si/uploads/probase/www/model/data/nwp_20261127-1200.zip")

        let incaRun = Timestamp(2026, 11, 27, 19, 30)
        let inca = ArsoDomain.inca_slovenia_1km
        #expect(inca.zipFileName(run: incaRun) == "nowcast_20261127-1900.zip")
        #expect(inca.zipUrl(run: incaRun) == "https://meteo.arso.gov.si/uploads/probase/www/nowcast/data/nowcast_20261127-1900.zip")

        let inca30 = ArsoDomain.inca_slovenia_1km_30min
        #expect(inca30.zipFileName(run: incaRun) == "nowcast_30min_20261127-1930.zip")
        #expect(inca30.zipUrl(run: incaRun) == "https://meteo.arso.gov.si/uploads/probase/www/nowcast/data/nowcast_30min_20261127-1930.zip")
    }

    @Test func variableDefinitionsAndGribMapping() throws {
        // Surface parameters
        let t2m = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 11, typeOfLevel: "heightAboveGround", level: 2))
        #expect(t2m.variable == .surface(.temperature_2m))
        #expect(t2m.multiplyAdd?.multiply == 1)
        #expect(t2m.multiplyAdd?.add == -273.15)
        #expect(!t2m.isAccumulated)
        #expect(t2m.variable.isElevationCorrectable)

        let rh2m = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 52, typeOfLevel: "heightAboveGround", level: 2))
        #expect(rh2m.variable == .surface(.relative_humidity_2m))
        #expect(rh2m.multiplyAdd?.multiply == 100)
        #expect(!rh2m.isAccumulated)

        let u10 = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 33, typeOfLevel: "heightAboveGround", level: 10))
        #expect(u10.variable == .surface(.wind_u_component_10m))
        #expect(u10.multiplyAdd == nil)

        let v10 = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 34, typeOfLevel: "heightAboveGround", level: 10))
        #expect(v10.variable == .surface(.wind_v_component_10m))
        #expect(v10.multiplyAdd == nil)

        let msl = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 2, typeOfLevel: "meanSea", level: 0))
        #expect(msl.variable == .surface(.pressure_msl))
        #expect(abs((msl.multiplyAdd?.multiply ?? 0) - 0.01) < 1e-6)

        let tcc = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 71, typeOfLevel: "surface", level: 0))
        #expect(tcc.variable == .surface(.cloud_cover))
        #expect(tcc.multiplyAdd?.multiply == 100)

        let precip = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 61, typeOfLevel: "surface", level: 0))
        #expect(precip.variable == .surface(.precipitation))
        #expect(precip.isAccumulated)

        // Surface pressure (param 1) and surface geopotential (param 6) are not stored as time-series variables
        #expect(ArsoGribParameter.fromGrib(indicatorOfParameter: 1, typeOfLevel: "surface", level: 0) == nil)
        #expect(ArsoGribParameter.fromGrib(indicatorOfParameter: 6, typeOfLevel: "surface", level: 0) == nil)

        // Pressure level parameters (925, 850, 700, 500 hPa)
        for level in ArsoDomain.pressureLevels {
            let temp = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 11, typeOfLevel: "isobaricInhPa", level: level))
            #expect(temp.variable == .pressure(ArsoPressureVariable(variable: .temperature, level: level)))
            #expect(temp.multiplyAdd?.add == -273.15)

            let gh = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 6, typeOfLevel: "isobaricInhPa", level: level))
            #expect(gh.variable == .pressure(ArsoPressureVariable(variable: .geopotential_height, level: level)))
            #expect(abs((gh.multiplyAdd?.multiply ?? 0) - (1 / 9.80665)) < 1e-6)

            let rh = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 52, typeOfLevel: "isobaricInhPa", level: level))
            #expect(rh.variable == .pressure(ArsoPressureVariable(variable: .relative_humidity, level: level)))
            #expect(rh.multiplyAdd?.multiply == 100)

            let u = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 33, typeOfLevel: "isobaricInhPa", level: level))
            #expect(u.variable == .pressure(ArsoPressureVariable(variable: .wind_u_component, level: level)))

            let v = try #require(ArsoGribParameter.fromGrib(indicatorOfParameter: 34, typeOfLevel: "isobaricInhPa", level: level))
            #expect(v.variable == .pressure(ArsoPressureVariable(variable: .wind_v_component, level: level)))
        }

        // Unsupported pressure level returns nil
        #expect(ArsoGribParameter.fromGrib(indicatorOfParameter: 11, typeOfLevel: "isobaricInhPa", level: 300) == nil)

        // RawValue round-trip
        #expect(ArsoVariable(rawValue: "temperature_2m") == .surface(.temperature_2m))
        #expect(ArsoVariable(rawValue: "temperature_850hPa") == .pressure(ArsoPressureVariable(variable: .temperature, level: 850)))

        // INCA 1km hourly nowcast parameters
        let incaTemp = try #require(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km, indicatorOfParameter: 11, typeOfLevel: "heightAboveGround", level: 2))
        #expect(incaTemp.variable == .surface(.temperature_2m))
        #expect(incaTemp.multiplyAdd?.add == -273.15)
        let incaU = try #require(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km, indicatorOfParameter: 33, typeOfLevel: "heightAboveGround", level: 10))
        #expect(incaU.variable == .surface(.wind_u_component_10m))
        let incaV = try #require(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km, indicatorOfParameter: 34, typeOfLevel: "heightAboveGround", level: 10))
        #expect(incaV.variable == .surface(.wind_v_component_10m))
        #expect(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km, indicatorOfParameter: 61, typeOfLevel: "surface", level: 0) == nil)
        #expect(ArsoIncaVariable(rawValue: "temperature_2m") == .temperature_2m)
        #expect(ArsoIncaVariable(rawValue: "pressure_msl") == nil)

        // INCA 1km 30-min nowcast parameters
        let incaPrecip = try #require(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km_30min, indicatorOfParameter: 61, typeOfLevel: "surface", level: 0))
        #expect(incaPrecip.variable == .surface(.precipitation))
        #expect(incaPrecip.multiplyAdd == nil)
        #expect(!incaPrecip.isAccumulated)
        let incaClearSky = try #require(ArsoGribParameter.fromGrib(domain: .inca_slovenia_1km_30min, indicatorOfParameter: 149, typeOfLevel: "surface", level: 0))
        #expect(incaClearSky.variable == .surface(.cloud_cover))
        #expect(incaClearSky.multiplyAdd?.multiply == -1)
        #expect(incaClearSky.multiplyAdd?.add == 100)
        #expect(ArsoInca30MinVariable(rawValue: "cloud_cover") == .cloud_cover)
        #expect(ArsoInca30MinVariable(rawValue: "temperature_2m") == nil)

        // Ensure INCA schema properties match ArsoSurfaceVariable used by ArsoDownloader
        for v in ArsoIncaVariable.allCases {
            let s = try #require(ArsoSurfaceVariable(rawValue: v.rawValue))
            #expect(v.omFileName == s.omFileName)
            #expect(v.scalefactor == s.scalefactor)
            #expect(v.unit == s.unit)
            #expect(v.storePreviousForecast == s.storePreviousForecast)
            #expect(v.isElevationCorrectable == s.isElevationCorrectable)
        }
        for v in ArsoInca30MinVariable.allCases {
            let s = try #require(ArsoSurfaceVariable(rawValue: v.rawValue))
            #expect(v.omFileName == s.omFileName)
            #expect(v.scalefactor == s.scalefactor)
            #expect(v.unit == s.unit)
            #expect(v.storePreviousForecast == s.storePreviousForecast)
            #expect(v.isElevationCorrectable == s.isElevationCorrectable)
        }
    }

    @Test func apiModelRegistration() async throws {
        let direct = try await MultiDomains.arso_aladin_slovenia_4km.getDomainAndVariable()
        #expect(direct != nil)
        let seamless = try await MultiDomains.arso_aladin_seamless.getDomainAndVariable()
        #expect(seamless != nil)
        let inca = try await MultiDomains.arso_inca_slovenia_1km.getDomainAndVariable()
        #expect(inca != nil)
        let inca30 = try await MultiDomains.arso_inca_slovenia_1km_30min.getDomainAndVariable()
        #expect(inca30 != nil)
        let arsoSeamless = try await MultiDomains.arso_seamless.getDomainAndVariable()
        #expect(arsoSeamless != nil)
        #expect(MultiDomains.arso_aladin_slovenia_4km.flatBufferModel == .undefined)
        #expect(MultiDomains.arso_aladin_seamless.flatBufferModel == .undefined)
        #expect(MultiDomains.arso_inca_slovenia_1km.flatBufferModel == .undefined)
        #expect(MultiDomains.arso_inca_slovenia_1km_30min.flatBufferModel == .undefined)
        #expect(MultiDomains.arso_seamless.flatBufferModel == .undefined)
    }
}
