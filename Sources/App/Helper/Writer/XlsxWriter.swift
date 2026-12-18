import Foundation
import Vapor


extension ForecastapiResult {
    func toXlsxResponse(timestamp: Timestamp, withLocationHeader: Bool = true, prefetchLookAhead: Int = OpenMeteo.prefetchLookAhead) async throws -> Response {
        var prefetchDone = prefetchLookAhead <= 0
        let multiLocation = results.count > 1
        /// Readers cache data across sections. Free a location only once its last section is written
        var remainingSections = variables.sectionCount

        let sheet = try XlsxWriter()
        if withLocationHeader {
            sheet.startRow()
            if multiLocation {
                sheet.write("location_id")
            }
            sheet.write("latitude")
            sheet.write("longitude")
            sheet.write("elevation")
            sheet.write("utc_offset_seconds")
            sheet.write("timezone")
            sheet.write("timezone_abbreviation")
            sheet.endRow()

            for location in results {
                sheet.startRow()
                guard let first = location.results.first else {
                    continue
                }
                if multiLocation {
                    sheet.write(location.locationId)
                }
                sheet.write(first.latitude, significantDigits: 4)
                sheet.write(first.longitude, significantDigits: 4)
                sheet.write(first.elevation ?? .nan, significantDigits: 0)
                sheet.write(location.utc_offset_seconds)
                sheet.write(location.timezone.identifier)
                sheet.write(location.timezone.abbreviation)
                sheet.endRow()
            }
        }

        if variables.currentVariables != nil {
            remainingSections -= 1
            for (i, location) in results.enumerated() {
                if !prefetchDone, prefetchLookAhead < results.count - i {
                    try await prefetchLocation(at: i + prefetchLookAhead)
                }
                try await location.current(variables: variables.currentVariables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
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
                try await location.minutely15(variables: variables.minutely15Variables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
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
                try await location.hourly(variables: variables.hourlyVariables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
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
                try await location.daily(variables: variables.dailyVariables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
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
                try await location.weekly(variables: variables.weeklyVariables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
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
                try await location.monthly(variables: variables.monthlyVariables)?.writeXlsx(into: sheet, utc_offset_seconds: location.utc_offset_seconds, location_id: multiLocation ? location.locationId : nil)
                if remainingSections == 0 {
                    location.releaseCache()
                }
            }
            prefetchDone = true
        }

        let data = sheet.write(timestamp: timestamp)
        let response = Response(body: .init(buffer: data))
        response.headers.replaceOrAdd(name: .contentType, value: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        response.headers.replaceOrAdd(name: .contentDisposition, value: "attachment; filename=\"open-meteo-\(results.first?.results.first?.formatedCoordinatesFilename ?? "").xlsx\"")
        return response
    }
}

extension ApiSectionString {
    fileprivate func writeXlsx(into sheet: XlsxWriter, utc_offset_seconds: Int, location_id: Int?) throws {
        if location_id == nil || location_id == 0 {
            if !sheet.isFirstRow {
                sheet.startRow()
                sheet.endRow()
            }
            sheet.startRow()
            if location_id != nil {
                sheet.write("location_id")
            }
            sheet.write("time")
            for e in columns {
                sheet.write("\(e.variable) (\(e.unit.abbreviation))")
            }
            sheet.endRow()
        }

        for (i, time) in time.enumerated() {
            sheet.startRow()
            if let location_id {
                sheet.write(location_id)
            }
            sheet.writeTimestamp(time.add(utc_offset_seconds))
            for e in columns {
                switch e.data {
                case .float(let a):
                    sheet.write(a[i], significantDigits: e.unit.significantDigits)
                case .timestamp(let a):
                    if a[i].isNoData {
                        sheet.write("")
                    } else {
                        sheet.writeTimestamp(a[i].add(utc_offset_seconds))
                    }
                }
            }
            sheet.endRow()
        }
    }
}

extension ApiSectionSingle {
    fileprivate func writeXlsx(into sheet: XlsxWriter, utc_offset_seconds: Int, location_id: Int?) throws {
        if location_id == nil || location_id == 0 {
            if !sheet.isFirstRow {
                sheet.startRow()
                sheet.endRow()
            }
            sheet.startRow()
            if location_id != nil {
                sheet.write("location_id")
            }
            sheet.write("time")
            for e in columns {
                sheet.write("\(e.variable) (\(e.unit.abbreviation))")
            }
            sheet.endRow()
        }

        sheet.startRow()
        if let location_id {
            sheet.write(location_id)
        }
        sheet.writeTimestamp(time.add(utc_offset_seconds))
        for e in columns {
            sheet.write(e.value, significantDigits: e.unit.significantDigits)
        }
        sheet.endRow()
    }
}
