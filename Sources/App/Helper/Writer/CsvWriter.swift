import Foundation
import Vapor


extension ForecastapiResult {
    /// Streaming CSV format. Once 16 KB of text is accumulated, flush to next handler -> response compressor
    func toCsvResponse(concurrencySlot: Int?, withLocationHeader: Bool = true, prefetchLookAhead: Int = OpenMeteo.prefetchLookAhead, logger: Logger) throws -> Response {
        let response = Response(body: .init(asyncStream: { writer in
            try await writer.submit(concurrencySlot: concurrencySlot, logger: logger) {
                var prefetchDone = prefetchLookAhead <= 0
                var b = BufferAndAsyncWriter(writer: writer)
                let multiLocation = results.count > 1
                /// Readers cache data across sections. Free a location only once its last section is written
                var remainingSections = variables.sectionCount

                if withLocationHeader {
                    if !multiLocation, let location = results.first, let first = location.results.first {
                        b.buffer.writeString("latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\n")
                        let elevation = first.elevation.map({ $0.isFinite ? "\($0)" : "NaN" }) ?? "NaN"
                        b.buffer.writeString("\(first.latitude),\(first.longitude),\(elevation),\(location.utc_offset_seconds),\(location.timezone.identifier),\(location.timezone.abbreviation)\n")
                    } else {
                        b.buffer.writeString("location_id,latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\n")
                        for location in results {
                            guard let first = location.results.first else {
                                continue
                            }
                            let elevation = first.elevation.map({ $0.isFinite ? "\($0)" : "NaN" }) ?? "NaN"
                            b.buffer.writeString("\(location.locationId),\(first.latitude),\(first.longitude),\(elevation),\(location.utc_offset_seconds),\(location.timezone.identifier),\(location.timezone.abbreviation)\n")
                        }
                    }
                }

                if variables.currentVariables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.current(variables: variables.currentVariables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                if variables.minutely15Variables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.minutely15(variables: variables.minutely15Variables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                if variables.hourlyVariables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.hourly(variables: variables.hourlyVariables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                if variables.dailyVariables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.daily(variables: variables.dailyVariables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                if variables.weeklyVariables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.weekly(variables: variables.weeklyVariables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                if variables.monthlyVariables != nil {
                    remainingSections -= 1
                    for (i, location) in results.enumerated() {
                        if !prefetchDone, prefetchLookAhead < results.count - i {
                            try await prefetchLocation(at: i + prefetchLookAhead)
                        }
                        try await location.monthly(variables: variables.monthlyVariables)?.writeCsv(into: &b, timeformat: timeformat, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                        if remainingSections == 0 {
                            location.releaseCache()
                        }
                    }
                    prefetchDone = true
                }
                try await b.flush()
                try await b.end()
            }
        }, count: -1))

        response.headers.replaceOrAdd(name: .contentType, value: "text/csv; charset=utf-8")
        response.headers.replaceOrAdd(name: .contentDisposition, value: "attachment; filename=\"open-meteo-\(results.first?.results.first?.formatedCoordinatesFilename ?? "").csv\"")
        return response
    }
}

extension ApiSectionSingle {
    fileprivate func writeCsv(into b: inout BufferAndAsyncWriter, timeformat: Timeformat, utc_offset_seconds: Int, location_id: Int?) async throws {
        if location_id == nil || location_id == 0 {
            if b.buffer.writerIndex != 0 {
                b.buffer.writeString("\n")
            }
            if location_id != nil {
                b.buffer.writeString("location_id,time")
            } else {
                b.buffer.writeString("time")
            }

            for e in columns {
                b.buffer.writeString(",\(e.variable) (\(e.unit.abbreviation))")
            }
            b.buffer.writeString("\n")
        }

        let time = self.time.formated(format: timeformat, utc_offset_seconds: utc_offset_seconds, quotedString: false)
        if let location_id {
            b.buffer.writeString("\(location_id),")
        }
        b.buffer.writeString(time)
        for e in columns {
            if e.value.isFinite {
                b.buffer.writeString(",\(e.value.formatted(decimals: e.unit.significantDigits))")
            } else {
                b.buffer.writeString(",NaN")
            }
        }
        b.buffer.writeString("\n")
        try await b.flushIfRequired()
    }
}

extension ApiSectionString {
    /// Write a single API section into the output buffer
    fileprivate func writeCsv(into b: inout BufferAndAsyncWriter, timeformat: Timeformat, utc_offset_seconds: Int, location_id: Int?) async throws {
        if location_id == nil || location_id == 0 {
            if b.buffer.writerIndex != 0 {
                b.buffer.writeString("\n")
            }
            if location_id != nil {
                b.buffer.writeString("location_id,time")
            } else {
                b.buffer.writeString("time")
            }

            for e in columns {
                b.buffer.writeString(",\(e.variable) (\(e.unit.abbreviation))")
            }
            b.buffer.writeString("\n")
        }

        for (i, time) in time.iterate(format: timeformat, utc_offset_seconds: utc_offset_seconds, quotedString: false, onlyDate: time.dtSeconds >= 86400).enumerated() {
            if let location_id {
                b.buffer.writeString("\(location_id),")
            }
            b.buffer.writeString(time)
            for e in columns {
                switch e.data {
                case .float(let a):
                    if a[i].isFinite {
                        b.buffer.writeString(",\(a[i].formatted(decimals: e.unit.significantDigits))")
                    } else {
                        b.buffer.writeString(",NaN")
                    }
                case .timestamp(let a):
                    if a[i].isNoData {
                        b.buffer.writeString(",")
                        break
                    }
                    switch timeformat {
                    case .iso8601:
                        b.buffer.writeString(",\(a[i].add(utc_offset_seconds).iso8601_YYYY_MM_dd_HH_mm)")
                    case .unixtime:
                        b.buffer.writeString(",\(a[i].timeIntervalSince1970)")
                    }
                }
            }
            b.buffer.writeString("\n")
            try await b.flushIfRequired()
        }
    }
}
