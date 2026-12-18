/// Bind columns across locations only while assembling the output graph.
struct OutputPreparation {
    let multipleLocations: Bool
    private var columns = [ColumnKey: PreparedLocations]()

    private struct ColumnKey: Hashable {
        let model: MultiDomains
        let section: ForecastSection
        let index: Int
        let time: TimerangeDt
        let members: Int
    }

    struct OutputModel {
        let domain: MultiDomains
        let point: ProcessedData.GridPoint?
    }

    mutating func bind(_ input: PreparedRead, model: OutputModel, section: ForecastSection, index: Int) -> PreparedOutput {
        guard multipleLocations else { return .single(input, model.point) }
        let key = ColumnKey(model: model.domain, section: section, index: index, time: input.time, members: input.memberCount)
        let group: PreparedLocations
        if let existing = columns[key] {
            group = existing
        } else {
            group = PreparedLocations()
            columns[key] = group
        }
        return .group(group, group.append(input, point: model.point))
    }

    mutating func finish() { columns.removeAll() }
}

enum PreparedOutput {
    case single(PreparedRead, ProcessedData.GridPoint?)
    case group(PreparedLocations, Int)

    func get() async throws -> (ProcessedData, Int) {
        switch self {
        case .single(let input, let point): return (try await input.get(grid: point.flatMap(ProcessedData.Grid.init(point:))), 0)
        case .group(let locations, let index): return (try await locations.get(), index)
        }
    }
}

/// Columns are in response order. Their inputs already include source times, previous
/// days, member selection and derived calculations. Writers only evaluate the plan.
struct PreparedSection<Variable> {
    enum Column {
        case field(Variable, PreparedOutput)
        case missing(Variable, members: Int)
        case calculated(() -> ApiColumn<Variable>)

        func get(units: ApiUnits, count: Int) async throws -> ApiColumn<Variable> {
            switch self {
            case .field(let variable, let input):
                let (result, location) = try await input.get()
                guard result.nTime == count else { throw ForecastApiError.generic(message: "Unexpected series length") }
                var members = [ApiArray]()
                members.reserveCapacity(result.nMembers)
                let conversion = units.conversion(from: result.unit)
                for member in 0..<result.nMembers {
                    members.append(.float(try conversion.series(result, location: location, member: member)))
                }
                return ApiColumn(variable: variable, unit: conversion.unit, variables: members)
            case .missing(let variable, let members):
                let missing = ApiArray.float(.init(repeating: .nan, count: count))
                return ApiColumn(variable: variable, unit: .undefined, variables: .init(repeating: missing, count: members))
            case .calculated(let calculate):
                return calculate()
            }
        }
    }

    let name: String
    let display: TimerangeDt
    let columns: [Column]

    func get(units: ApiUnits) async throws -> ApiSection<Variable> {
        let values = try await columns.asyncMap { try await $0.get(units: units, count: display.count) }
        return ApiSection(name: name, time: display, columns: values)
    }
}

extension PreparedSection where Variable: GenericVariableMixable {
    /// Seasonal weekly and monthly sections omit unsupported fields.
    static func seasonal(model: OutputPreparation.OutputModel, section: ForecastSection, name: String, variables: [Variable], time: TimerangeDt, reader: any GenericReaderOptionalProtocol<Variable>, batch: ReadBatch) -> Self {
        let settings = time.toSettings()
        let columns: [Column] = variables.enumerated().compactMap { index, variable in
            guard let input = reader.getPrepared(variable: variable, time: settings, in: batch) else { return nil }
            return .field(variable, batch.outputs.bind(input, model: model, section: section, index: index))
        }
        return Self(name: name, display: time, columns: columns)
    }
}

extension PreparedSection where Variable == ForecastVariable {
    static func weather(model: OutputPreparation.OutputModel, section: ForecastSection, name: String, variables: [Variable], read: TimerangeDt, display: TimerangeDt, ensemble: EnsembleSelection, reader: any GenericReaderOptionalProtocol<Variable>, batch: ReadBatch) -> Self {
        let lat = reader.modelLat
        let lon = reader.modelLon
        let columns: [Column] = variables.enumerated().map { index, variable in
            let (input, previousDay) = variable.variableAndPreviousDay
            if case .surface(let surface) = input {
                switch surface.variable {
                case .is_day:
                    return .calculated {
                        let data = Zensun.calculateIsDay(timeRange: read, lat: lat, lon: lon)
                        return .init(variable: variable, unit: .dimensionlessInteger, variables: [.float(data)])
                    }
                case .terrestrial_radiation, .terrestrial_radiation_instant:
                    let instant = surface.variable == .terrestrial_radiation_instant
                    return .calculated {
                        let data = instant ? Zensun.extraTerrestrialRadiationInstant(latitude: lat, longitude: lon, timerange: read)
                            : Zensun.extraTerrestrialRadiationBackwards(latitude: lat, longitude: lon, timerange: read)
                        return .init(variable: variable, unit: .wattPerSquareMetre, variables: [.float(data)])
                    }
                default:
                    break
                }
            }
            let selection: EnsembleSelection = variable.onlySingleMember ? .none : ensemble
            let settings = read.toSettings(previousDay: previousDay, ensemble: selection)
            guard let plan = reader.getPrepared(variable: input, time: settings, in: batch) else {
                return .missing(variable, members: selection.count)
            }
            return .field(variable, batch.outputs.bind(plan, model: model, section: section, index: index))
        }
        return Self(name: name, display: display, columns: columns)
    }

    func current(units: ApiUnits) async throws -> ApiSectionSingle<Variable> {
        let values = try await columns.asyncMap { input -> ApiColumnSingle<Variable> in
            switch input {
            case .field(let variable, let output):
                let (result, location) = try await output.get()
                guard result.nTime == 1, let value = try result.series(location: location, member: 0).first else {
                    throw ForecastApiError.generic(message: "Missing current value")
                }
                let conversion = units.conversion(from: result.unit)
                return .init(variable: variable, unit: conversion.unit, value: conversion.apply(value))
            case .missing(let variable, _):
                return .init(variable: variable, unit: .undefined, value: .nan)
            case .calculated(let calculate):
                let column = calculate()
                guard case .float(let data) = column.variables.first, let value = data.first else {
                    throw ForecastApiError.generic(message: "Missing current value")
                }
                return .init(variable: column.variable, unit: column.unit, value: value)
            }
        }
        return .init(name: name, time: display.range.lowerBound, dtSeconds: display.dtSeconds, columns: values)
    }
}

extension PreparedSection where Variable == ForecastVariableDaily {
    static func daily(model: OutputPreparation.OutputModel, variables: [Variable], time: ForecastApiTimeRange, zone: TimezoneWithOffset, ensemble: EnsembleSelection, floodEnsemble: Bool, timeUnit: SiUnit, reader: any GenericReaderOptionalProtocol<Variable>, batch: ReadBatch) -> Self {
        let lat = reader.modelLat
        let lon = reader.modelLon
        // Local midnight includes fractional timezone offsets. Each pair is calculated once.
        let days = time.dailyDisplay.range
        var sun: (rise: [Timestamp], set: [Timestamp])?
        var moon: (rise: [Timestamp], set: [Timestamp])?
        let columns: [Column] = variables.enumerated().map { index, variable in
            switch variable {
            case .sunrise, .sunset:
                return .calculated {
                    let events = sun ?? Zensun.calculateSunRiseSet(timeRange: days, lat: lat, lon: lon, utcOffsetSeconds: zone.utcOffsetSeconds)
                    sun = events
                    return .init(variable: variable, unit: timeUnit, variables: [.timestamp(variable == .sunrise ? events.rise : events.set)])
                }
            case .moonrise, .moonset:
                return .calculated {
                    let events = moon ?? Moon.calculateMoonRiseSet(timeRange: days, lat: lat, lon: lon)
                    moon = events
                    return .init(variable: variable, unit: timeUnit, variables: [.timestamp(variable == .moonrise ? events.rise : events.set)])
                }
            case .moon_phase:
                return .calculated { .init(variable: variable, unit: .fraction, variables: [.float(Moon.calculateMoonPhase(timeRange: days))]) }
            case .daylight_duration:
                return .calculated { .init(variable: variable, unit: .seconds, variables: [.float(Zensun.calculateDaylightDuration(localMidnight: days, lat: lat))]) }
            default:
                // GloFAS stores its 51 ensemble members in separate files.
                let selection: EnsembleSelection = variable == .river_discharge && floodEnsemble ? .separateFiles(51) : ensemble
                let settings = time.dailyRead.toSettings(ensemble: selection)
                guard let plan = reader.getPrepared(variable: variable, time: settings, in: batch) else {
                    return .missing(variable, members: selection.count)
                }
                return .field(variable, batch.outputs.bind(plan, model: model, section: .daily, index: index))
            }
        }
        return Self(name: "daily", display: time.dailyDisplay, columns: columns)
    }
}
