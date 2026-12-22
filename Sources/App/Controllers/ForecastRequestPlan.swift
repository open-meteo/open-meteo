import Vapor
import Foundation

/// Validate endpoint policy and parse output columns once, before looking up any model files.
struct ForecastRequestPlan {
    typealias Output = ForecastapiResult<MultiDomainsReader>

    let params: ApiQueryParameter
    let output: MultiDomainsReader.Options
    let currentTime: Timestamp
    let forecastDaysMax: Int
    let forecastDayDefault: Int
    let pastDaysMax: Int
    let allowedRange: Range<Timestamp>
    let temporalResolution: ApiTemporalResolution
    let domains: [MultiDomains]
    let options: GenericReaderOptions
    let cellSelection: GridSelectionMode
    let biasCorrection: Bool
    let has15minutely: Bool
    let include15Min: Bool
    let variables: Output.RequestVariables
    let nVariablesAdjusted: Int

    init(controller: WeatherApiController, params: ApiQueryParameter, type: WeatherApiController.ApiType, currentTime: Timestamp) throws {
        self.params = params
        self.output = .init(params)
        self.currentTime = currentTime
        self.has15minutely = controller.has15minutely
        let currentTimeHour0 = currentTime.with(hour: 0)

        let historyStartDate: Timestamp
        let historyEndDate: Timestamp? = type == .climate ? Timestamp(2051, 1, 1) : nil
        let temporalResolutionDefault: ApiTemporalResolution
        switch type {
        case .none:
            forecastDaysMax = 217
            forecastDayDefault = 7
            historyStartDate = Timestamp(1940, 1, 1)
            temporalResolutionDefault = .hourly
        case .forecast:
            forecastDaysMax = 16
            forecastDayDefault = 7
            historyStartDate = currentTimeHour0.subtract(days: 93)
            temporalResolutionDefault = .hourly
        case .archive:
            forecastDaysMax = 1
            forecastDayDefault = 1
            historyStartDate = Timestamp(1940, 1, 1)
            temporalResolutionDefault = .hourly
        case .historicalForecast:
            forecastDaysMax = 16
            forecastDayDefault = 1
            historyStartDate = Timestamp(2016, 1, 1)
            temporalResolutionDefault = .hourly
        case .previousRuns:
            forecastDaysMax = 16
            forecastDayDefault = 7
            historyStartDate = Timestamp(2016, 1, 1)
            temporalResolutionDefault = .hourly
        case .satellite:
            forecastDaysMax = 1
            forecastDayDefault = 1
            historyStartDate = Timestamp(1983, 1, 1)
            temporalResolutionDefault = .hourly
        case .singleRunsApi:
            forecastDaysMax = 16
            forecastDayDefault = 7
            historyStartDate = Timestamp(2023, 1, 1)
            temporalResolutionDefault = .hourly
        case .seasonal:
            forecastDaysMax = 217
            forecastDayDefault = 183
            historyStartDate = Timestamp(2025, 9, 1)
            temporalResolutionDefault = .hourly_6
        case .ensemble:
            forecastDaysMax = 36
            forecastDayDefault = 7
            historyStartDate = currentTimeHour0.subtract(days: 93)
            temporalResolutionDefault = .hourly
        case .marine:
            forecastDaysMax = 16
            forecastDayDefault = 7
            historyStartDate = Timestamp(1940, 1, 1)
            temporalResolutionDefault = .hourly
        case .airQuality:
            forecastDaysMax = 7
            forecastDayDefault = 5
            historyStartDate = Timestamp(2013, 1, 1)
            temporalResolutionDefault = .hourly
        case .climate:
            forecastDaysMax = 14
            forecastDayDefault = 7
            historyStartDate = Timestamp(1950, 1, 1)
            temporalResolutionDefault = .hourly
        case .flood:
            forecastDaysMax = 366
            forecastDayDefault = 92
            historyStartDate = Timestamp(1984, 1, 1)
            temporalResolutionDefault = .hourly
        }
        let run = params.run
        switch type {
        case .none, .seasonal, .ensemble:
            break
        case .singleRunsApi:
            guard run != nil else {
                throw ForecastApiError.parameterIsRequired(name: "run")
            }
        case .forecast, .archive, .historicalForecast, .previousRuns, .satellite, .marine, .airQuality, .climate, .flood:
            guard run == nil else {
                throw ForecastApiError.parameterMustNotBeSet(name: "run")
            }
        }
        cellSelection = params.cell_selection ?? (type == .marine ? .sea : .land)
        biasCorrection = !(params.disable_bias_correction ?? false)

        pastDaysMax = (currentTimeHour0.timeIntervalSince1970 - historyStartDate.timeIntervalSince1970) / 86400
        allowedRange = historyStartDate ..< (historyEndDate ?? currentTimeHour0.add(days: forecastDaysMax))

        let domainsParam = try MultiDomains.load(commaSeparatedOptional: params.models)?.map({ $0 == .best_match ? controller.defaultModel : $0 }) ?? [controller.defaultModel]
        if type == .ensemble, domainsParam.contains(.best_match) == true {
            throw ForecastApiError.generic(message: "Model 'best_match' is not supported by the Ensemble API. Please select a specific ensemble model.")
        }
        switch type {
        case .ensemble:
            // Translate domain names from Ensemble API for compatibility
            domains = domainsParam.map{$0.remappedToEnsembleApi}
        case .airQuality:
            // Air quality API used domains=auto, global or europe
            let camsDomains = try (params.domains.map({ [$0] }) ?? CamsApiDomain.load(commaSeparatedOptional: params.models) ?? [.auto])
            domains = camsDomains.map(\.multiDomain)
        default:
            domains = domainsParam
        }

        let paramsMinutely = controller.has15minutely ? try ForecastVariable.load(commaSeparatedOptional: params.minutely_15) : nil
        let defaultCurrentWeather = [ForecastVariable.surface(.init(.temperature, 0)), .surface(.init(.windspeed, 0)), .surface(.init(.winddirection, 0)), .surface(.init(.is_day, 0)), .surface(.init(.weathercode, 0))]
        let paramsCurrent: [ForecastVariable]? = !controller.hasCurrentWeather ? nil : params.current_weather == true ? defaultCurrentWeather : try ForecastVariable.load(commaSeparatedOptional: params.current)
        let paramsHourly = try ForecastVariable.load(commaSeparatedOptional: params.hourly)
        let paramsDaily = try ForecastVariableDaily.load(commaSeparatedOptional: params.daily)
        let paramsWeekly = try ForecastVariableWeekly.load(commaSeparatedOptional: params.weekly)
        let paramsMonthly = try ForecastVariableMonthly.load(commaSeparatedOptional: params.monthly)

        let nParamsHourly = paramsHourly?.count ?? 0
        let nParamsMinutely = paramsMinutely?.count ?? 0
        let nParamsCurrent = paramsCurrent?.count ?? 0
        let nParamsDaily = paramsDaily?.count ?? 0
        let nParamsWeekly = paramsWeekly?.count ?? 0
        let nParamsMonthly = paramsMonthly?.count ?? 0
        let nVariableNonEnsemble = (nParamsWeekly + nParamsMonthly) * domains.count
        let nVariables = (nParamsHourly + nParamsMinutely + nParamsCurrent + nParamsDaily) * domains.reduce(0, { $0 + $1.countEnsembleMember }) + nVariableNonEnsemble
        // Currently the old calculation basically blocks climate data access very early. Adjust weigthing a bit
        nVariablesAdjusted = type == .seasonal ? nVariables / 24 / 5 : nVariables
        options = try params.readerOptions()
        temporalResolution = params.temporal_resolution ?? temporalResolutionDefault

        /// Only read 15 minutely data if actually necessary
        include15Min = params.current?.isEmpty == false || params.minutely_15?.isEmpty == false || params.current_weather == true || (params.temporal_resolution?.dtSeconds ?? 3600) <= 30*60

        variables = .init(currentVariables: paramsCurrent, minutely15Variables: paramsMinutely, hourlyVariables: paramsHourly, dailyVariables: paramsDaily, weeklyVariables: paramsWeekly, monthlyVariables: paramsMonthly)
    }

    private struct ModelPlan {
        let domain: MultiDomains
        let mapping: MultiDomains.DomainReaderMapping?
        let options: GenericReaderOptions
    }

    /// Pin the run for all locations. A nil mapping denotes location-dependent model selection.
    private func resolve(_ domain: MultiDomains, mapping: MultiDomains.DomainReaderMapping?) async throws -> ModelPlan {
        var options = options
        if domain.useLatestRun && options.run == nil {
            options.run = try await mapping?.gridForBoundingBoxRequests?.getLatestFullRun()?.toIsoDateTime()
        }
        return ModelPlan(domain: domain, mapping: mapping, options: options)
    }

    private func validate(count: Int, maximum: Int?) throws {
        if let maximum, count > maximum {
            OmMetrics.requestsTooManyLocationsTotal.add(1, ordering: .relaxed)
            throw ForecastApiError.generic(message: "Only up to \(maximum) locations can be requested at once")
        }
    }

    private func timeRange(_ date: ApiQueryStartEndRanges?, timezone: TimezoneWithOffset) throws -> ForecastApiTimeRange {
        if params.run != nil {
            try params.validateSingleRunAggregationsAlignWithLocalPeriodStart(timezone: timezone)
        }
        return try params.getTimerange2(timezone: timezone, current: currentTime, forecastDaysDefault: forecastDayDefault, forecastDaysMax: forecastDaysMax, startEndDate: date, allowedRange: allowedRange, pastDaysMax: pastDaysMax)
    }

    private func model(_ domain: MultiDomains, _ readers: MultiDomains.ForecastReaderResult, time: ForecastApiTimeRange, timezone: TimezoneWithOffset, gridPoint: ProcessedData.GridPoint? = nil) -> MultiDomainsReader {
        MultiDomainsReader(domain: domain, readers: readers, output: output, has15minutely: has15minutely, time: time, timezone: timezone, currentTime: currentTime, temporalResolution: temporalResolution, gridPoint: gridPoint)
    }

    private func weight(_ time: ForecastApiTimeRange) -> Float {
        Output.locationWeight(duration: time.dailyRead.range.durationSeconds, variables: nVariablesAdjusted)
    }

    func makeResult(info: Request.ApiRequestInfo) async throws -> Output {
        let maxLocations = info.numberOfLocationsMaximum
        if params.bounding_box.isEmpty {
            // Even the shortest request costs at least one unit per point.
            try validate(count: params.latitude.count, maximum: maxLocations)
            try await info.checkCost(Float(params.latitude.count) * Output.locationWeight(duration: 0, variables: nVariablesAdjusted))
        }
        var locations = [Output.PerLocation]()
        switch try params.prepareCoordinates(allowTimezones: true) {
        case .coordinates(let coordinates):
            try validate(count: coordinates.count, maximum: maxLocations)
            let times = try coordinates.map { try timeRange($0.startEndDate, timezone: $0.timezone) }
            try await info.checkCost(times.reduce(0) { $0 + weight($1) })
            OmMetrics.recordModelRequest(models: domains, locationCount: coordinates.count)
            let models = try await domains.asyncMap { domain in
                try await resolve(domain, mapping: domain.getDomainAndVariable(include15Min: include15Min))
            }
            locations.reserveCapacity(coordinates.count)
            var previousElevation: Float?
            for (point, time) in zip(coordinates, times) {
                let c = point.coordinate
                let elevation: Float
                if params.elevation.isEmpty {
                    if params.latitude.count == 1, let previousElevation {
                        elevation = previousElevation
                    } else {
                        elevation = try await Dem90.read(lat: c.latitude, lon: c.longitude)
                        previousElevation = elevation
                    }
                } else {
                    elevation = c.elevation
                }
                let readers: [MultiDomainsReader] = try await models.asyncCompactMap { plan in
                    guard let r = try await plan.domain.getReaders(lat: c.latitude, lon: c.longitude, elevation: elevation, mode: cellSelection, options: plan.options, biasCorrection: biasCorrection, include15Min: include15Min, mapping: plan.mapping) else {
                        return nil
                    }
                    if coordinates.count == 1 && models.count == 1 && r.hourly == nil && r.daily == nil && r.weekly == nil && r.monthly == nil {
                        throw ForecastApiError.noDataAvailableForThisLocation
                    }
                    return model(plan.domain, r, time: time, timezone: point.timezone)
                }
                guard !readers.isEmpty else { throw ForecastApiError.noDataAvailableForThisLocation }
                let local = TimerangeLocal(range: time.dailyRead.range, utcOffsetSeconds: point.timezone.utcOffsetSeconds)
                locations.append(.init(timezone: point.timezone, time: local, locationId: c.locationId, results: readers))
            }
        case .boundingBox(let bbox, let dates, let timezone):
            let times = try dates.isEmpty ? [timeRange(nil, timezone: timezone)] : dates.map { try timeRange($0, timezone: timezone) }
            let perPoint = times.reduce(Float(0)) { $0 + weight($1) }
            var estimatedCost: Float = 0
            var mappings = [(MultiDomains, MultiDomains.DomainReaderMapping, Int)]()
            for domain in domains {
                guard let mapping = try await domain.getDomainAndVariable(), let grid = mapping.gridForBoundingBoxRequests?.grid, grid.nx > 0 else {
                    throw ForecastApiError.generic(message: "Bounding box calls not supported for domain \(domain)")
                }
                guard let count = grid.estimatedNumberOfGridCells(boundingBox: bbox) else {
                    throw ForecastApiError.generic(message: "Bounding box calls not supported for grid of domain \(domain)")
                }
                try validate(count: count, maximum: maxLocations)
                estimatedCost += Float(count) * perPoint
                mappings.append((domain, mapping, count))
            }
            try await info.checkCost(estimatedCost)
            var countedModels = Set<MultiDomains>()
            for (domain, mapping, estimate) in mappings {
                let plan = try await resolve(domain, mapping: mapping)
                guard let grid = mapping.gridForBoundingBoxRequests?.grid, let points = grid.findBox(boundingBox: bbox) else {
                    throw ForecastApiError.generic(message: "Bounding box calls not supported for grid of domain \(domain)")
                }

                // Native grids estimate by area. Their materialized point IDs give a
                // tighter bound before any per-point readers are initialized.
                let minimum = points.underestimatedCount
                if minimum > estimate {
                    try validate(count: minimum, maximum: maxLocations)
                    estimatedCost += Float(minimum - estimate) * perPoint
                    try await info.checkCost(estimatedCost)
                }

                // Keep date-major output order and reuse the same grid selection across dates.
                let first = locations.count
                var pointCount = 0
                for (index, time) in times.enumerated() {
                    let local = TimerangeLocal(range: time.dailyRead.range, utcOffsetSeconds: timezone.utcOffsetSeconds)
                    if index == 0 {
                        for point in points {
                            let r = try await domain.getReaders(gridpoint: point, mapping: plan.mapping, options: plan.options)
                            let id = locations.count - first
                            let gridPoint = ProcessedData.GridPoint(x: point % grid.nx, y: point / grid.nx)
                            locations.append(.init(timezone: timezone, time: local, locationId: id, results: [model(domain, r, time: time, timezone: timezone, gridPoint: gridPoint)]))
                        }
                        pointCount = locations.count - first
                    } else {
                        for id in 0..<pointCount {
                            let base = locations[first + id].results[0]
                            locations.append(.init(timezone: timezone, time: local, locationId: id, results: [model(domain, base.readers, time: time, timezone: timezone, gridPoint: base.gridPoint)]))
                        }
                    }
                }
                if countedModels.insert(domain).inserted {
                    OmMetrics.recordModelRequest(models: [domain], locationCount: locations.count - first)
                }
            }
        }
        return Output(timeformat: params.timeformatOrDefault, results: locations, variables: variables, nVariablesTimesDomains: nVariablesAdjusted)
    }
}
