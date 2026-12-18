import Foundation
import Vapor
import FlatBuffers
import OpenMeteoSdk

protocol FlatBuffersVariable: RawRepresentableString {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta
}

protocol ForecastapiResponder {
    func calculateQueryWeight() -> Float
    func response(format: ForecastResultFormatWithOptions?, concurrencySlot: Int?, prefetchLookAhead: Int, logger: Logger) async throws -> Response
}

protocol ForecastModel: SendableMetatype, SpatialPositionProvider {
    associatedtype Output: ModelFlatbufferSerialisable

    var latitude: Float { get }
    var longitude: Float { get }
    var elevation: Float? { get }

    func prepare(variables: ForecastapiResult<Self>.RequestVariables, in batch: ReadBatch) async throws -> Output
}

protocol ModelFlatbufferSerialisable {
    associatedtype HourlyVariable: FlatBuffersVariable
    associatedtype DailyVariable: FlatBuffersVariable
    associatedtype WeeklyVariable: FlatBuffersVariable
    associatedtype MonthlyVariable: FlatBuffersVariable

    /// 0=all members start at control, 1=Members start at `member01` (Used in CFSv2)
    static var memberOffset: Int { get }

    var flatBufferModel: openmeteo_sdk_Model { get }
    var modelName: String {get}


    var latitude: Float { get }
    var longitude: Float { get }

    /// Desired elevation from a DEM. Used in statistical downscaling
    var elevation: Float? { get }

    /// Release this location when the writer finishes the current pass.
    func releaseCache()

    func current() async throws -> ApiSectionSingle<HourlyVariable>?
    func hourly() async throws -> ApiSection<HourlyVariable>?
    func minutely15() async throws -> ApiSection<HourlyVariable>?
    func daily() async throws -> ApiSection<DailyVariable>?
    func monthly() async throws -> ApiSection<MonthlyVariable>?
    func weekly() async throws -> ApiSection<WeeklyVariable>?
}

struct FlatBuffersVariableNone: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        return FlatBufferVariableMeta(variable: .undefined)
    }

    init?(rawValue: String) {
        return nil
    }

    var rawValue: String {
        return "undefined"
    }
}


extension ModelFlatbufferSerialisable {
    static var memberOffset: Int {
        return 0
    }

    func releaseCache() {}

}

extension ForecastModel {
    /// e.g. `52.52N13.42E38m`
    var formatedCoordinatesFilename: String {
        let lat = latitude < 0 ? "\(abs(latitude).formatted(decimals: 2))S" : "\(latitude.formatted(decimals: 2))N"
        let ele = elevation.map { $0.isFinite ? "\($0.formatted(decimals: 0))m" : "" } ?? ""
        return longitude < 0 ? "\(lat)\(abs(longitude).formatted(decimals: 2))W\(ele)" : "\(lat)\(longitude.formatted(decimals: 2))E\(ele)"
    }
}

enum ForecastSection { case current, minutely, hourly, daily, weekly, monthly }

/// Stores the API output for multiple locations
struct ForecastapiResult<Model: ForecastModel>: ForecastapiResponder {
    let timeformat: Timeformat
    /// per location, per model
    let results: [PerLocation]

    /// Variable count weighted by model, used for rate limiting.
    let nVariablesTimesDomains: Int

    struct RequestVariables {
        let currentVariables: [Model.Output.HourlyVariable]?
        let minutely15Variables: [Model.Output.HourlyVariable]?
        let hourlyVariables: [Model.Output.HourlyVariable]?
        let dailyVariables: [Model.Output.DailyVariable]?
        let weeklyVariables: [Model.Output.WeeklyVariable]?
        let monthlyVariables: [Model.Output.MonthlyVariable]?

        var sections: [ForecastSection] {
            var result = [ForecastSection]()
            result.reserveCapacity(6)
            if currentVariables != nil { result.append(.current) }
            if minutely15Variables != nil { result.append(.minutely) }
            if hourlyVariables != nil { result.append(.hourly) }
            if dailyVariables != nil { result.append(.daily) }
            if weeklyVariables != nil { result.append(.weekly) }
            if monthlyVariables != nil { result.append(.monthly) }
            return result
        }

        func selecting(_ section: ForecastSection) -> Self {
            Self(currentVariables: section == .current ? currentVariables : nil,
                 minutely15Variables: section == .minutely ? minutely15Variables : nil,
                 hourlyVariables: section == .hourly ? hourlyVariables : nil,
                 dailyVariables: section == .daily ? dailyVariables : nil,
                 weeklyVariables: section == .weekly ? weeklyVariables : nil,
                 monthlyVariables: section == .monthly ? monthlyVariables : nil)
        }
    }

    let variables: RequestVariables


    init(timeformat: Timeformat, results: [PerLocation], currentVariables: [Model.Output.HourlyVariable]?, minutely15Variables: [Model.Output.HourlyVariable]?, hourlyVariables: [Model.Output.HourlyVariable]?, dailyVariables: [Model.Output.DailyVariable]?, weeklyVariables: [Model.Output.WeeklyVariable]?, monthlyVariables: [Model.Output.MonthlyVariable]?, nVariablesTimesDomains: Int = 1) {
        self.init(timeformat: timeformat, results: results, variables: RequestVariables(currentVariables: currentVariables, minutely15Variables: minutely15Variables, hourlyVariables: hourlyVariables, dailyVariables: dailyVariables, weeklyVariables: weeklyVariables, monthlyVariables: monthlyVariables), nVariablesTimesDomains: nVariablesTimesDomains)
    }

    init(timeformat: Timeformat, results: [PerLocation], variables: RequestVariables, nVariablesTimesDomains: Int) {
        self.timeformat = timeformat
        self.results = results
        self.nVariablesTimesDomains = nVariablesTimesDomains
        self.variables = variables
    }

    struct PerLocation {
        let timezone: TimezoneWithOffset
        let time: TimerangeLocal
        let locationId: Int
        let results: [Model]

        var utc_offset_seconds: Int {
            timezone.utcOffsetSeconds
        }

    }

    struct PreparedLocation {
        let timezone: TimezoneWithOffset
        let locationId: Int
        let results: [Model.Output]

        var utc_offset_seconds: Int { timezone.utcOffsetSeconds }

        func runAllSections(variables: RequestVariables) async throws -> [ApiSectionString] {
            return [
                try await minutely15(variables: variables.minutely15Variables),
                try await hourly(variables: variables.hourlyVariables),
                try await daily(variables: variables.dailyVariables),
                try await weekly(variables: variables.weeklyVariables),
                try await monthly(variables: variables.monthlyVariables)
            ].compactMap({ $0 })
        }

        func current(variables: [Model.Output.HourlyVariable]?) async throws -> ApiSectionSingle<String>? {
            guard variables != nil else {
                return nil
            }
            let sections = try await results.asyncCompactMap({ perModel -> ApiSectionSingle<String>? in
                guard let h = try await perModel.current() else {
                    return nil
                }
                return ApiSectionSingle<String>(name: h.name, time: h.time, dtSeconds: h.dtSeconds, columns: h.columns.map { c in
                    let variable = results.count > 1 ? "\(c.variable.rawValue)_\(perModel.modelName)" : c.variable.rawValue
                    return ApiColumnSingle<String>(variable: variable, unit: c.unit, value: c.value)
                })
            })
            guard let first = sections.first else {
                return nil
            }
            return ApiSectionSingle<String>(name: first.name, time: first.time, dtSeconds: first.dtSeconds, columns: sections.flatMap { $0.columns })
        }

        /// Merge all hourly sections and prefix with the domain name if required
        func hourly(variables: [Model.Output.HourlyVariable]?) async throws -> ApiSectionString? {
            guard variables != nil else {
                return nil
            }
            let run: [ApiSectionString] = try await results.asyncCompactMap({ perModel -> ApiSectionString? in
                guard let h = try await perModel.hourly() else {
                    return nil
                }
                return h.toApiSectionString(memberOffset: Model.Output.memberOffset, model: results.count > 1 ? perModel : nil)
            })
            return try run.merge()
        }

        func daily(variables: [Model.Output.DailyVariable]?) async throws -> ApiSectionString? {
            guard variables != nil else {
                return nil
            }
            let run: [ApiSectionString] = try await results.asyncCompactMap({ perModel -> ApiSectionString? in
                guard let h = try await perModel.daily() else {
                    return nil
                }
                return h.toApiSectionString(memberOffset: Model.Output.memberOffset, model: results.count > 1 ? perModel : nil)
            })
            return try run.merge()
        }
        func minutely15(variables: [Model.Output.HourlyVariable]?) async throws -> ApiSectionString? {
            guard variables != nil else {
                return nil
            }
            let run: [ApiSectionString] = try await results.asyncCompactMap({ perModel -> ApiSectionString? in
                guard let h = try await perModel.minutely15() else {
                    return nil
                }
                return h.toApiSectionString(memberOffset: Model.Output.memberOffset, model: results.count > 1 ? perModel : nil)
            })
            return try run.merge()
        }

        func weekly(variables: [Model.Output.WeeklyVariable]?) async throws -> ApiSectionString? {
            guard variables != nil else {
                return nil
            }
            let run: [ApiSectionString] = try await results.asyncCompactMap({ perModel -> ApiSectionString? in
                guard let h = try await perModel.weekly() else {
                    return nil
                }
                return h.toApiSectionString(memberOffset: Model.Output.memberOffset, model: results.count > 1 ? perModel : nil)
            })
            return try run.merge()
        }
        func monthly(variables: [Model.Output.MonthlyVariable]?) async throws -> ApiSectionString? {
            guard variables != nil else {
                return nil
            }
            let run: [ApiSectionString] = try await results.asyncCompactMap({ perModel -> ApiSectionString? in
                guard let h = try await perModel.monthly() else {
                    return nil
                }
                return h.toApiSectionString(memberOffset: Model.Output.memberOffset, model: results.count > 1 ? perModel : nil)
            })
            return try run.merge()
        }
    }

    /// Output the given result set with a specified format
    /// timestamp and fixedGenerationTime are used to overwrite dynamic fields in unit tests
    func response(format: ForecastResultFormatWithOptions?, concurrencySlot: Int? = nil, prefetchLookAhead: Int = OpenMeteo.prefetchLookAhead, logger: Logger) async throws -> Response {
        if case .xlsx = format, results.count > 100 {
            throw ForecastApiError.generic(message: "XLSX supports only up to 100 locations")
        }
        let sectionMajor: Bool
        switch format {
        case .csv, .xlsx: sectionMajor = true
        default: sectionMajor = false
        }
        let stream = try await ForecastStream(request: self, lookAhead: prefetchLookAhead, sectionMajor: sectionMajor)
        switch format ?? .json() {
        case .json(let fixedGenerationTime):
            return try stream.toJsonResponse(fixedGenerationTime: fixedGenerationTime, concurrencySlot: concurrencySlot, logger: logger)
        case .xlsx(let timestamp, let locationInformation):
            switch locationInformation {
            case .omit:
                return try await stream.toXlsxResponse(timestamp: timestamp, withLocationHeader: false)
            case .section:
                return try await stream.toXlsxResponse(timestamp: timestamp, withLocationHeader: true)
            }
        case .csv(let locationInformation):
            switch locationInformation {
                case .omit:
                return try stream.toCsvResponse(concurrencySlot: concurrencySlot, withLocationHeader: false, logger: logger)
                case .section:
                return try stream.toCsvResponse(concurrencySlot: concurrencySlot, withLocationHeader: true, logger: logger)
            }
        case .flatbuffers(let fixedGenerationTime):
            return try stream.toFlatbuffersResponse(fixedGenerationTime: fixedGenerationTime, concurrencySlot: concurrencySlot, logger: logger)
        }
    }

    /// Calculate excess weight of an API query. The following factors are considered:
    /// - 14 days of data are considered a weight of 1
    /// - 10 weather variables are a weight of 1
    /// - The number of dails and weather variables is scaled linearly afterwards. E.g. 15 weather variales, account for 1.5 weight.
    /// - Number of locations
    ///
    /// `weight = max(variables / 10, variables / 10 * days / 14) * locations`
    ///
    /// See: https://github.com/open-meteo/open-meteo/issues/438#issuecomment-1722945326
    static func locationWeight(duration: Int, variables: Int) -> Float {
        let days = Float(duration / 86400) / 14
        let fields = Float(variables) / 10
        return max(1, fields, days * fields)
    }

    func calculateQueryWeight() -> Float {
        results.reduce(0) { $0 + Self.locationWeight(duration: $1.time.range.durationSeconds, variables: nVariablesTimesDomains) }
    }
}



enum ApiArray {
    case float([Float])
    case timestamp([Timestamp])

    var count: Int {
        switch self {
        case .float(let a):
            return a.count
        case .timestamp(let a):
            return a.count
        }
    }
}

struct ApiColumn<Variable> {
    let variable: Variable
    let unit: SiUnit
    // one entry per ensemble member
    let variables: [ApiArray]
}

/// Similar to ApiColumn, but no separation for multipl ensemble members anymore
struct ApiColumnString {
    let variable: String
    let unit: SiUnit
    let data: ApiArray
}

/// Contain a single value
struct ApiColumnSingle<Variable> {
    let variable: Variable
    let unit: SiUnit
    let value: Float
}

struct ApiColumnSingleString {
    let variable: String
    let unit: SiUnit
    let value: Float
}

struct ApiSection<Variable> {
    // e.g. hourly or daily
    let name: String
    let time: TimerangeDt
    let columns: [ApiColumn<Variable>]
}

struct ApiSectionString {
    // e.g. hourly or daily
    let name: String
    let time: TimerangeDt
    let columns: [ApiColumnString]
}

/// Sfore current weather information giving only a single value per variable
struct ApiSectionSingle<Variable> {
    let name: String
    let time: Timestamp
    let dtSeconds: Int
    let columns: [ApiColumnSingle<Variable>]
}

extension ApiSection where Variable: RawRepresentableString {
    func toApiSectionString<Model: ModelFlatbufferSerialisable>(memberOffset: Int, model: Model?) -> ApiSectionString {
        return ApiSectionString(name: name, time: time, columns: columns.flatMap { c in
            return c.variables.enumerated().map { member, data in
                let member = member + memberOffset
                let variableAndMember = member > 0 ? "\(c.variable.rawValue)_member\(member.zeroPadded(len: 2))" : c.variable.rawValue
                let variable = model.map { "\(variableAndMember)_\($0.modelName)" } ?? variableAndMember
                return ApiColumnString(variable: variable, unit: c.unit, data: data)
            }
        })
    }

}

extension Array where Element == ApiSectionString {
    func merge() throws -> ApiSectionString? {
        guard let first = self.first else {
            return nil
        }
        guard !self.contains(where: { $0.time.dtSeconds != first.time.dtSeconds }) else {
            throw ForecastApiError.cannotReturnModelsWithDifferentTimeIntervals
        }
        return ApiSectionString(name: first.name, time: first.time, columns: self.flatMap { $0.columns })
    }
}

enum ForecastResultFormat: String, StringEnumHashable, Codable {
    case json
    case xlsx
    case csv
    case flatbuffers

}

enum ForecastResultFormatWithOptions {
    /// fixedGenerationTime is used to overwrite dynamic fields in unit tests
    case json(fixedGenerationTime: Double? = nil)
    /// timestamp is used to overwrite dynamic fields in unit tests
    case xlsx(timestamp: Timestamp = .now(), locationInformation: OutputLocationInformation = .section)
    case csv(locationInformation: OutputLocationInformation = .section)
    /// fixedGenerationTime is used to overwrite dynamic fields in unit tests
    case flatbuffers(fixedGenerationTime: Double? = nil)
}

/// Simplify flush commands
struct BufferAndAsyncWriter{
    let writer: any AsyncBodyStreamWriter
    var buffer: ByteBuffer

    /// Number of buffered bytes after which `flushIfRequired` hands the buffer to the response stream.
    /// Every flush suspends the generating task until the event loop accepted the chunk. With a few KB, multi-location
    /// responses paid one round trip to the event loop per location. 16 KB keeps the buffer small enough for the
    /// CPU cache while reducing the number of flushes by more than 5x.
    @usableFromInline static let flushThreshold = 16 * 1024

    @inlinable init(writer: any AsyncBodyStreamWriter) {
        self.writer = writer
        self.buffer = ByteBufferAllocator().buffer(capacity: 4 * 1024)
    }

    /// Check if enough data has been written to the buffer and flush if required
    @inlinable mutating func flushIfRequired() async throws {
        if buffer.writerIndex > Self.flushThreshold {
            try await flush()
        }
    }

    @inlinable mutating func flush() async throws {
        guard buffer.writerIndex > 0 else {
            return
        }
        let bufferCopy = buffer
        try await writer.writeBuffer(bufferCopy)
        buffer.moveWriterIndex(to: 0)
    }

    @inlinable mutating func end() async throws {
        try await writer.write(.end)
    }
}

extension Timestamp {
    func formated(format: Timeformat, utc_offset_seconds: Int, quotedString: Bool) -> String {
        switch format {
        case .iso8601:
            let iso = add(utc_offset_seconds).iso8601_YYYY_MM_dd_HH_mm
            if quotedString {
                return "\"\(iso)\""
            }
            return iso
        case .unixtime:
            return "\(timeIntervalSince1970)"
        }
    }
}

extension Sequence where Element == Timestamp {
    func iterate(format: Timeformat, utc_offset_seconds: Int, quotedString: Bool, onlyDate: Bool) -> TimestampFormattingSequence<Self> {
        TimestampFormattingSequence(base: self, format: format, offset: utc_offset_seconds, quoted: quotedString, onlyDate: onlyDate)
    }
}

struct TimestampFormattingSequence<Base: Sequence>: Sequence where Base.Element == Timestamp {
    let base: Base
    let format: Timeformat
    let offset: Int
    let quoted: Bool
    let onlyDate: Bool

    func makeIterator() -> Iterator {
        Iterator(base: base.makeIterator(), format: format, offset: offset, quote: quoted ? "\"" : "", onlyDate: onlyDate)
    }

    struct Iterator: IteratorProtocol {
        var base: Base.Iterator
        let format: Timeformat
        let offset: Int
        let quote: String
        let onlyDate: Bool
        var cachedDay: Int?
        var date = ""

        mutating func next() -> String? {
            guard let raw = base.next() else { return nil }
            if raw.isNoData { return "null" }
            switch format {
            case .unixtime:
                return String(raw.timeIntervalSince1970)
            case .iso8601:
                let local = raw.add(offset)
                let seconds = local.timeIntervalSince1970.moduloPositive(86400)
                let day = local.timeIntervalSince1970 - seconds
                if day != cachedDay {
                    cachedDay = day
                    date = "\(quote)\(local.iso8601_YYYY_MM_dd)\(onlyDate ? quote : "T")"
                }
                if onlyDate {
                    return date
                }
                let hour = (seconds / 3600).zeroPadded(len: 2)
                let minute = (seconds / 60 % 60).zeroPadded(len: 2)
                return "\(date)\(hour):\(minute)\(quote)"
            }
        }
    }
}
