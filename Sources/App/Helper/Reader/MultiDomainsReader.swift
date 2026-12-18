import OpenMeteoSdk

/// Model selection and grid lookup are complete. This value contains no response state
/// and can be used to build independent output graphs for different sets of variables.
struct MultiDomainsReader: ForecastModel {
    struct Options {
        let units: ApiUnits
        let currentWeather: Bool
        let floodEnsemble: Bool
        let timeUnit: SiUnit

        init(_ query: ApiQueryParameter) {
            units = ApiUnits(query)
            currentWeather = query.current_weather
            floodEnsemble = query.ensemble
            timeUnit = query.timeformatOrDefault.unit
        }
    }

    let domain: MultiDomains
    let readers: MultiDomains.ForecastReaderResult
    let output: Options
    let has15minutely: Bool
    let time: ForecastApiTimeRange
    let timezone: TimezoneWithOffset
    let currentTime: Timestamp
    let temporalResolution: ApiTemporalResolution
    let gridPoint: ProcessedData.GridPoint?

    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        readers.hourly?.visitGridPoints(visit)
        readers.daily?.visitGridPoints(visit)
        readers.weekly?.visitGridPoints(visit)
        readers.monthly?.visitGridPoints(visit)
    }

    var latitude: Float { readers.hourly?.modelLat ?? readers.daily?.modelLat ?? .nan }
    var longitude: Float { readers.hourly?.modelLon ?? readers.daily?.modelLon ?? .nan }
    var elevation: Float? { readers.hourly?.targetElevation ?? readers.daily?.targetElevation }

    func prepare(variables: ForecastapiResult<Self>.RequestVariables, in batch: ReadBatch) -> PreparedForecast {
        let model = OutputPreparation.OutputModel(domain: domain, point: gridPoint)
        let count = domain.countEnsembleMember
        let ensemble: EnsembleSelection = count > 1 ? .all(count) : .none
        let current = readers.hourly.flatMap { reader in
            variables.currentVariables.map { fields in
                let dt = has15minutely ? 900 : 3600
                let now = TimerangeDt(start: currentTime.floor(toNearest: dt), nTime: 1, dtSeconds: dt)
                return PreparedSection.weather(model: model, section: .current, name: output.currentWeather ? "current_weather" : "current",
                                               variables: fields, read: now, display: now, ensemble: .none, reader: reader, batch: batch)
            }
        }
        let minutely = readers.hourly.flatMap { reader in
            variables.minutely15Variables.map { fields in
                PreparedSection.weather(model: model, section: .minutely, name: "minutely_15", variables: fields,
                                        read: time.minutely15, display: time.minutely15, ensemble: ensemble, reader: reader, batch: batch)
            }
        }
        let hourly = readers.hourly.flatMap { reader in
            variables.hourlyVariables.map { fields in
                let dt = temporalResolution.dtSeconds ?? reader.modelDtSeconds
                return PreparedSection.weather(model: model, section: .hourly, name: "hourly", variables: fields,
                                               read: time.hourlyRead.with(dtSeconds: dt), display: time.hourlyDisplay.with(dtSeconds: dt),
                                               ensemble: ensemble, reader: reader, batch: batch)
            }
        }
        let daily = readers.daily.flatMap { reader in
            variables.dailyVariables.map { fields in
                PreparedSection.daily(model: model, variables: fields, time: time, zone: timezone, ensemble: ensemble,
                                      floodEnsemble: output.floodEnsemble, timeUnit: output.timeUnit, reader: reader, batch: batch)
            }
        }
        let weekly = readers.weekly.flatMap { reader in
            variables.weeklyVariables.map { fields in
                PreparedSection.seasonal(model: model, section: .weekly, name: "weekly", variables: fields,
                                         time: time.weeklyRead, reader: reader, batch: batch)
            }
        }
        let monthly = readers.monthly.flatMap { reader in
            variables.monthlyVariables.map { fields in
                PreparedSection.seasonal(model: model, section: .monthly, name: "monthly", variables: fields,
                                         time: time.monthlyRead, reader: reader, batch: batch)
            }
        }
        return PreparedForecast(domain: domain, latitude: latitude, longitude: longitude, elevation: elevation, units: output.units,
                                currentSection: current, minutelySection: minutely, hourlySection: hourly, dailySection: daily,
                                weeklySection: weekly, monthlySection: monthly)
    }
}

private extension ForecastApiTimeRange {
    var weeklyRead: TimerangeDt {
        // The first Monday after the Unix epoch is four days after Thursday.
        let monday = 4 * 86400
        let week = 7 * 86400
        return TimerangeDt(start: dailyRead.range.lowerBound.add(-monday).floor(toNearest: week).add(monday),
                           to: dailyRead.range.upperBound.add(-monday).ceil(toNearest: week).add(monday), dtSeconds: week)
    }

    var monthlyRead: TimerangeDt {
        let months = dailyRead.toYearMonth()
        return TimerangeDt(start: months.lowerBound.timestamp, to: months.upperBound.timestamp, dtSeconds: .dtSecondsMonthly)
    }
}

/// Writers receive only the selected sections and metadata. Dropping the output releases
/// its references to native files, shared calculations and location groups.
struct PreparedForecast: ModelFlatbufferSerialisable {
    let domain: MultiDomains
    let latitude: Float
    let longitude: Float
    let elevation: Float?
    let units: ApiUnits
    let currentSection: PreparedSection<ForecastVariable>?
    let minutelySection: PreparedSection<ForecastVariable>?
    let hourlySection: PreparedSection<ForecastVariable>?
    let dailySection: PreparedSection<ForecastVariableDaily>?
    let weeklySection: PreparedSection<ForecastVariableWeekly>?
    let monthlySection: PreparedSection<ForecastVariableMonthly>?

    var flatBufferModel: openmeteo_sdk_Model { domain.flatBufferModel }
    var modelName: String { domain.rawValue }

    func current() async throws -> ApiSectionSingle<ForecastVariable>? { try await currentSection?.current(units: units) }
    func minutely15() async throws -> ApiSection<ForecastVariable>? { try await minutelySection?.get(units: units) }
    func hourly() async throws -> ApiSection<ForecastVariable>? { try await hourlySection?.get(units: units) }
    func daily() async throws -> ApiSection<ForecastVariableDaily>? { try await dailySection?.get(units: units) }
    func weekly() async throws -> ApiSection<ForecastVariableWeekly>? { try await weeklySection?.get(units: units) }
    func monthly() async throws -> ApiSection<ForecastVariableMonthly>? { try await monthlySection?.get(units: units) }
}
