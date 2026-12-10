import Synchronization

/// Prefetches several variables or files at the same time, with a fixed number of extra workers shared by the whole process
enum PrefetchConcurrency {
    /// Extra workers left to take. Reads of a network file system block a thread of the shared pool, so the number is fixed for the whole process
    final class Budget: Sendable {
        private let free: Atomic<Int>

        init(_ workers: Int) {
            free = Atomic(workers)
        }

        func take() -> Bool {
            var before = free.load(ordering: .relaxed)
            while before > 0 {
                let (exchanged, original) = free.compareExchange(expected: before, desired: before - 1, ordering: .relaxed)
                if exchanged {
                    return true
                }
                before = original
            }
            return false
        }

        func giveBack() {
            free.add(1, ordering: .relaxed)
        }
    }

    /// On a network file system every file open and index read is a round trip, so they overlap. Without one, items stay in order
    static let budget = Budget(OpenMeteo.dataReadBackendPread ? 2 : 0)

    /// The readers are not `Sendable`, but prefetching only reads them
    private final class Work<T>: @unchecked Sendable {
        let items: [T]
        let body: (T) async throws -> Void
        private let next = Atomic(0)

        init(_ items: [T], _ body: @escaping (T) async throws -> Void) {
            self.items = items
            self.body = body
        }

        func run() async throws {
            while true {
                try Task.checkCancellation()
                let i = next.add(1, ordering: .relaxed).oldValue
                guard i < items.count else {
                    return
                }
                try await body(items[i])
            }
        }
    }

    /// Run `body` for every item. The caller always works through the items itself; extra workers join as far as the budget has any left, so a busy process prefetches in order as before. The first error is thrown
    static func forEach<T>(_ items: [T], budget: Budget = budget, _ body: @escaping (T) async throws -> Void) async throws {
        var extra = 0
        while extra < items.count - 1, budget.take() {
            extra += 1
        }
        guard extra > 0 else {
            for item in items {
                try await body(item)
            }
            return
        }
        let work = Work(items, body)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<extra {
                group.addTask {
                    defer { budget.giveBack() }
                    try await work.run()
                }
            }
            try await work.run()
            for try await _ in group {}
        }
    }
}
