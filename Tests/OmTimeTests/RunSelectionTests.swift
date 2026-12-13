import OmTime
import Testing

@Suite struct RunSelectionTests {
    @Test func existingDateRange() throws {
        let runs = try Timestamp.parseRangeOrRuns("20250804-20250806")
        #expect(runs.count == 12)
        #expect(runs.first == Timestamp(2025, 8, 4))
        #expect(runs.last == Timestamp(2025, 8, 6, 18))
        #expect(zip(runs, runs.dropFirst()).allSatisfy { $1.timeIntervalSince1970 - $0.timeIntervalSince1970 == 21600 })
    }

    @Test func mixedRangesDaysAndRuns() throws {
        let runs = try Timestamp.parseRangeOrRuns("20250804-20250806,2025090112,20250918")
        #expect(runs.count == 17)
        #expect(runs[12] == Timestamp(2025, 9, 1, 12))
        #expect(Array(runs.suffix(4)) == [0, 6, 12, 18].map { Timestamp(2025, 9, 18, $0) })
        #expect(try Timestamp.parseRangeOrRuns("2025091818") == [Timestamp(2025, 9, 18, 18)])
    }

    @Test func overlappingRangesAndExplicitHours() throws {
        let runs = try Timestamp.parseRangeOrRuns(" 2025090212 , 2025090118 - 2025090206,2025090200,2025090118 ")
        #expect(runs == [Timestamp(2025, 9, 1, 18), Timestamp(2025, 9, 2), Timestamp(2025, 9, 2, 6), Timestamp(2025, 9, 2, 12)])
        #expect(try Timestamp.parseRangeOrRuns("2025090112-20250901") == [Timestamp(2025, 9, 1, 12), Timestamp(2025, 9, 1, 18)])
        #expect(try Timestamp.parseRangeOrRuns("20240229").count == 4)
    }

    @Test func configurableModelInterval() throws {
        for hours in [1, 3, 6, 12, 24] {
            let runs = try Timestamp.parseRangeOrRuns("20250901-20250902", modelUpdateDt: hours * 3600)
            #expect(runs.count == 48 / hours)
            #expect(runs.first == Timestamp(2025, 9, 1))
            #expect(runs.last == Timestamp(2025, 9, 2, 24 - hours))
        }
        #expect(try Timestamp.parseRangeOrRuns("2025090103", modelUpdateDt: 3600) == [Timestamp(2025, 9, 1, 3)])
        #expect(throws: (any Error).self) {
            try Timestamp.parseRangeOrRuns("2025090106", modelUpdateDt: 12 * 3600)
        }
    }

    @Test func subhourlyModelInterval() throws {
        #expect(try Timestamp.parseRangeOrRuns("20250901", modelUpdateDt: 1800).count == 48)
        #expect(try Timestamp.parseRangeOrRuns("202509011230-202509011330", modelUpdateDt: 1800)
            == [Timestamp(2025, 9, 1, 12, 30), Timestamp(2025, 9, 1, 13), Timestamp(2025, 9, 1, 13, 30)])
        #expect(try Timestamp.parseRangeOrRuns("20250901123030", modelUpdateDt: 30) == [Timestamp(2025, 9, 1, 12, 30, 30)])
    }

    @Test func invalidModelIntervals() {
        for interval in [0, -3600, 5 * 3600, 86401, Int.max] {
            #expect(throws: (any Error).self) {
                try Timestamp.parseRangeOrRuns("20250901", modelUpdateDt: interval)
            }
        }
    }

    @Test func rejectsMalformedInput() {
        for input in ["", " ", ",", "20250901,", "20250901,,20250902", "20250804-2025080",
                      "202509012", "202500918", "2025090101", "2025090124", "202509011230",
                      "20250902-20250901", "2025090118-2025090112", "20250229", "20250431",
                      "20250001", "abcdefgh", "20250901-", "20250901-20250902-20250903"] {
            #expect(throws: (any Error).self) {
                try Timestamp.parseRangeOrRuns(input)
            }
        }
    }
}
