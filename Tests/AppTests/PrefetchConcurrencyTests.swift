import Testing
@testable import App

@Suite struct PrefetchConcurrencyTests {
    private actor Counter {
        var running = 0
        var peak = 0
        var seen = [Int]()

        func enter(_ item: Int) {
            running += 1
            peak = max(peak, running)
            seen.append(item)
        }

        func leave() {
            running -= 1
        }
    }

    private struct Failure: Error {}

    private func run(_ budget: PrefetchConcurrency.Budget, _ counter: Counter) async throws {
        try await PrefetchConcurrency.forEach(Array(0..<20), budget: budget) { item in
            await counter.enter(item)
            try await Task.sleep(nanoseconds: 20_000_000)
            await counter.leave()
        }
    }

    @Test(arguments: [0, 3, 8]) func runsEveryItemWithinTheBudget(extra: Int) async throws {
        let counter = Counter()
        try await run(.init(extra), counter)
        #expect(await counter.seen.sorted() == Array(0..<20))
        #expect(await counter.peak <= extra + 1)
        if extra == 0 {
            #expect(await counter.seen == Array(0..<20))
        }
    }

    @Test func givesTheWorkersBackAlsoAfterAnError() async throws {
        let budget = PrefetchConcurrency.Budget(3)
        for _ in 0..<3 {
            await #expect(throws: Failure.self) {
                try await PrefetchConcurrency.forEach([1, 2, 3, 4, 5], budget: budget) { item in
                    if item == 2 {
                        throw Failure()
                    }
                }
            }
        }
        #expect(budget.take() && budget.take() && budget.take())
        #expect(!budget.take())
    }
}
