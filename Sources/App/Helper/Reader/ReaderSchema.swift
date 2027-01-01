/// Selects the fields available to one reader. Multiple products can use the
/// same domain, including probability-only and ensemble spread readers.
enum ReaderSchema: Sendable {
    case aiconSurface
    case bom
    case bomOrSpread
    case cams
    case cerra
    case chmi
    case chmiSurface
    case cma
    case cmip6
    case dmi
    case dwdIconD2EpsGlobal
    case dwdIconD2EpsGlobalOrSpread
    case dwdIconEpsGlobal
    case dwdIconEpsGlobalOrSpread
    case dwdIconEuEpsGlobal
    case dwdIconEuEpsGlobalOrSpread
    case dwdSis
    case ecmwf
    case ecmwfAifs
    case ecmwfAifsOrSpread
    case ecmwfEC46SixHourly
    case ecmwfEC46SixHourlyOrSpread
    case ecmwfEC46Weekly
    case ecmwfEcdpsAifsEuropeEnsemble
    case ecmwfEcdpsAifsEuropeEnsembleOrSpread
    case ecmwfEcdpsIfs
    case ecmwfEcdpsIfsEuropeEnsemble
    case ecmwfEcdpsIfsEuropeEnsembleOrSpread
    case ecmwfEcdpsWam
    case ecmwfIfs
    case ecmwfIfsOrSpread
    case ecmwfSeasDailySingleLevel
    case ecmwfSeasMonthly
    case ecmwfSeasSingleLevelOrSpread
    case ecmwfWave
    case ecmwfWaveOrSpread
    case era5
    case eumetsatLsaSaf
    case eumetsatSarah
    case gefs025
    case gefs025OrSpread
    case gefs05
    case gefs05OrSpread
    case gem
    case gemOrSpread
    case geoSphere
    case geoSphereClaef
    case gfs013
    case gfs025
    case gfsGraphCast
    case gfsGraphCastOrSpread
    case gfsUvIndex
    case gfsWave
    case gfsWaveOrSpread
    case gloFas
    case goes
    case hrrr
    case hrrr15Min
    case icon
    case iconModelLevel
    case iconWave
    case italiaMeteoArpae
    case jaxaHimawari
    case jma
    case jmaPressure
    case jmaSurface
    case kma
    case knmi
    case metNo
    case meteoFrance
    case meteoSwiss
    case meteoSwissOrSpread
    case mfCurrent
    case mfSST
    case mfWave
    case nam
    case nbmSurface
    case ncepRrfs
    case ncepRrfs15Min
    case ncepRrfsEnsemble
    case probability
    case ukmo
    case ukmoGlobalDeterministic
    case ukmoGlobalEnsemble
    case ukmoGlobalEnsembleOrSpread
    case ukmoUkvEnsemble
    case ukmoUkvEnsembleOrSpread
    case weatherNext
    case weatherNext3Station
    case weatherNext3Surface
    case weatherNextOrSpread

    func field(_ key: WeatherVariable) -> WeatherField? {
        switch self {
        case .aiconSurface: return AiconSurfaceVariable.fromWeather(key)?.weatherField
        case .bom: return BomVariable.fromWeather(key)?.weatherField
        case .bomOrSpread: return VariableOrSpread<BomVariable>.fromWeather(key)?.weatherField
        case .cams: return CamsVariable.fromWeather(key)?.weatherField
        case .cerra: return CerraVariable.fromWeather(key)?.weatherField
        case .chmi: return ChmiVariable.fromWeather(key)?.weatherField
        case .chmiSurface: return ChmiSurfaceVariable.fromWeather(key)?.weatherField
        case .cma: return CmaVariable.fromWeather(key)?.weatherField
        case .cmip6: return Cmip6Variable.fromWeather(key)?.weatherField
        case .dmi: return DmiVariable.fromWeather(key)?.weatherField
        case .dwdIconD2EpsGlobal: return DwdIconD2EpsGlobalVariable.fromWeather(key)?.weatherField
        case .dwdIconD2EpsGlobalOrSpread: return VariableOrSpread<DwdIconD2EpsGlobalVariable>.fromWeather(key)?.weatherField
        case .dwdIconEpsGlobal: return DwdIconEpsGlobalVariable.fromWeather(key)?.weatherField
        case .dwdIconEpsGlobalOrSpread: return VariableOrSpread<DwdIconEpsGlobalVariable>.fromWeather(key)?.weatherField
        case .dwdIconEuEpsGlobal: return DwdIconEuEpsGlobalVariable.fromWeather(key)?.weatherField
        case .dwdIconEuEpsGlobalOrSpread: return VariableOrSpread<DwdIconEuEpsGlobalVariable>.fromWeather(key)?.weatherField
        case .dwdSis: return DwdSisVariable.fromWeather(key)?.weatherField
        case .ecmwf: return EcmwfVariable.fromWeather(key)?.weatherField
        case .ecmwfAifs: return EcmwfAifsVariable.fromWeather(key)?.weatherField
        case .ecmwfAifsOrSpread: return VariableOrSpread<EcmwfAifsVariable>.fromWeather(key)?.weatherField
        case .ecmwfEC46SixHourly: return EcmwfEC46Variable6Hourly.fromWeather(key)?.weatherField
        case .ecmwfEC46SixHourlyOrSpread: return VariableOrSpread<EcmwfEC46Variable6Hourly>.fromWeather(key)?.weatherField
        case .ecmwfEC46Weekly: return EcmwfEC46VariableWeekly.fromWeather(key)?.weatherField
        case .ecmwfEcdpsAifsEuropeEnsemble: return EcmwfEcdpsAifsEuropeEnsembleVariable.fromWeather(key)?.weatherField
        case .ecmwfEcdpsAifsEuropeEnsembleOrSpread: return VariableOrSpread<EcmwfEcdpsAifsEuropeEnsembleVariable>.fromWeather(key)?.weatherField
        case .ecmwfEcdpsIfs: return EcmwfEcdpsIfsVariable.fromWeather(key)?.weatherField
        case .ecmwfEcdpsIfsEuropeEnsemble: return EcmwfEcdpsIfsEuropeEnsembleVariable.fromWeather(key)?.weatherField
        case .ecmwfEcdpsIfsEuropeEnsembleOrSpread: return VariableOrSpread<EcmwfEcdpsIfsEuropeEnsembleVariable>.fromWeather(key)?.weatherField
        case .ecmwfEcdpsWam: return EcmwfEcdpsWamVariable.fromWeather(key)?.weatherField
        case .ecmwfIfs: return EcmwfIfsVariable.fromWeather(key)?.weatherField
        case .ecmwfIfsOrSpread: return VariableOrSpread<EcmwfIfsVariable>.fromWeather(key)?.weatherField
        case .ecmwfSeasDailySingleLevel: return EcmwfSeasVariableDailySingleLevel.fromWeather(key)?.weatherField
        case .ecmwfSeasMonthly: return EcmwfSeasVariableMonthly.fromWeather(key)?.weatherField
        case .ecmwfSeasSingleLevelOrSpread: return VariableOrSpread<EcmwfSeasVariableSingleLevel>.fromWeather(key)?.weatherField
        case .ecmwfWave: return EcmwfWaveVariable.fromWeather(key)?.weatherField
        case .ecmwfWaveOrSpread: return VariableOrSpread<EcmwfWaveVariable>.fromWeather(key)?.weatherField
        case .era5: return Era5Variable.fromWeather(key)?.weatherField
        case .eumetsatLsaSaf: return EumetsatLsaSafVariable.fromWeather(key)?.weatherField
        case .eumetsatSarah: return EumetsatSarahVariable.fromWeather(key)?.weatherField
        case .gefs025: return Gefs025Variable.fromWeather(key)?.weatherField
        case .gefs025OrSpread: return VariableOrSpread<Gefs025Variable>.fromWeather(key)?.weatherField
        case .gefs05: return Gefs05Variable.fromWeather(key)?.weatherField
        case .gefs05OrSpread: return VariableOrSpread<Gefs05Variable>.fromWeather(key)?.weatherField
        case .gem: return GemVariable.fromWeather(key)?.weatherField
        case .gemOrSpread: return VariableOrSpread<GemVariable>.fromWeather(key)?.weatherField
        case .geoSphere: return GeoSphereVariable.fromWeather(key)?.weatherField
        case .geoSphereClaef: return GeoSphereClaefVariable.fromWeather(key)?.weatherField
        case .gfs013: return Gfs013Variable.fromWeather(key)?.weatherField
        case .gfs025: return Gfs025Variable.fromWeather(key)?.weatherField
        case .gfsGraphCast: return GfsGraphCastVariable.fromWeather(key)?.weatherField
        case .gfsGraphCastOrSpread: return VariableOrSpread<GfsGraphCastVariable>.fromWeather(key)?.weatherField
        case .gfsUvIndex: return GfsUvIndexVariable.fromWeather(key)?.weatherField
        case .gfsWave: return GfsWaveVariable.fromWeather(key)?.weatherField
        case .gfsWaveOrSpread: return VariableOrSpread<GfsWaveVariable>.fromWeather(key)?.weatherField
        case .gloFas: return GloFasVariable.fromWeather(key)?.weatherField
        case .goes: return GoesVariable.fromWeather(key)?.weatherField
        case .hrrr: return HrrrVariable.fromWeather(key)?.weatherField
        case .hrrr15Min: return Hrrr15MinVariable.fromWeather(key)?.weatherField
        case .icon: return IconVariable.fromWeather(key)?.weatherField
        case .iconModelLevel: return IconModelLevelVariable.fromWeather(key)?.weatherField
        case .iconWave: return IconWaveVariable.fromWeather(key)?.weatherField
        case .italiaMeteoArpae: return ItaliaMeteoArpaeVariable.fromWeather(key)?.weatherField
        case .jaxaHimawari: return JaxaHimawariVariable.fromWeather(key)?.weatherField
        case .jma: return JmaVariable.fromWeather(key)?.weatherField
        case .jmaPressure: return JmaPressureVariable.fromWeather(key)?.weatherField
        case .jmaSurface: return JmaSurfaceVariable.fromWeather(key)?.weatherField
        case .kma: return KmaVariable.fromWeather(key)?.weatherField
        case .knmi: return KnmiVariable.fromWeather(key)?.weatherField
        case .metNo: return MetNoVariable.fromWeather(key)?.weatherField
        case .meteoFrance: return MeteoFranceVariable.fromWeather(key)?.weatherField
        case .meteoSwiss: return MeteoSwissVariable.fromWeather(key)?.weatherField
        case .meteoSwissOrSpread: return VariableOrSpread<MeteoSwissVariable>.fromWeather(key)?.weatherField
        case .mfCurrent: return MfCurrentVariable.fromWeather(key)?.weatherField
        case .mfSST: return MfSSTVariable.fromWeather(key)?.weatherField
        case .mfWave: return MfWaveVariable.fromWeather(key)?.weatherField
        case .nam: return NamVariable.fromWeather(key)?.weatherField
        case .nbmSurface: return NbmSurfaceVariable.fromWeather(key)?.weatherField
        case .ncepRrfs: return NcepRrfsVariable.fromWeather(key)?.weatherField
        case .ncepRrfs15Min: return NcepRrfs15MinVariable.fromWeather(key)?.weatherField
        case .ncepRrfsEnsemble: return NcepRrfsEnsembleVariable.fromWeather(key)?.weatherField
        case .probability: return ProbabilityVariable.fromWeather(key)?.weatherField
        case .ukmo: return UkmoVariable.fromWeather(key)?.weatherField
        case .ukmoGlobalDeterministic: return SurfaceAndPressureVariable<UkmoGlobalDeterministicSurfaceVariable, UkmoPressureVariable>.fromWeather(key)?.weatherField
        case .ukmoGlobalEnsemble: return UkmoGlobalEnsembleVariable.fromWeather(key)?.weatherField
        case .ukmoGlobalEnsembleOrSpread: return VariableOrSpread<UkmoGlobalEnsembleVariable>.fromWeather(key)?.weatherField
        case .ukmoUkvEnsemble: return UkmoUkvEnsembleVariable.fromWeather(key)?.weatherField
        case .ukmoUkvEnsembleOrSpread: return VariableOrSpread<UkmoUkvEnsembleVariable>.fromWeather(key)?.weatherField
        case .weatherNext: return WeatherNextVariable.fromWeather(key)?.weatherField
        case .weatherNext3Station: return WeatherNext3Variable<WeatherNext3StationField>.fromWeather(key)?.weatherField
        case .weatherNext3Surface: return WeatherNext3Variable<WeatherNext3SurfaceField>.fromWeather(key)?.weatherField
        case .weatherNextOrSpread: return VariableOrSpread<WeatherNextVariable>.fromWeather(key)?.weatherField
        }
    }
}
