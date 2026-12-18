/// Collect all hourly windows in one batch before expanding their derived inputs.
struct HourlyPreparation {
    /// Copies of the same hourly reader (including the daily converter's copy) share an identity.
    final class Scope: Hashable {
        static func == (lhs: Scope, rhs: Scope) -> Bool { lhs === rhs }
        func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }

    private struct Key: Hashable {
        let scope: Scope
        let variable: ForecastVariable
        let previousDay: Int
        let fileMember: Int
        let step: Int
        let phase: Int
        let eager: Bool
    }

    private var windows = [Key: ReadWindows<Window>]()
    private var pending = [Window]()
    private typealias Build = (TimerangeDtAndSettings, ReadBatch) -> PreparedRead

    mutating func request(scope: Scope, variable: ForecastVariable, time: TimerangeDtAndSettings, exact: Bool, eager: Bool,
                          build: @escaping (TimerangeDtAndSettings, ReadBatch) -> PreparedRead) -> PreparedRead {
        let start = time.range.lowerBound.timeIntervalSince1970
        let step = time.dtSeconds
        guard step > 0 else {
            return PreparedRead(time: time.time) { throw ForecastApiError.generic(message: "Invalid hourly timestep") }
        }
        let key = Key(scope: scope, variable: variable, previousDay: time.previousDay, fileMember: time.ensembleMember,
                      step: step, phase: ((start % step) + step) % step, eager: eager)
        let source = windows[key, default: .init()].resolve(include: { $0.include(time, exact: exact) }, merge: { candidate, target in
            guard target.include(candidate.settings, exact: exact) else { return false }
            candidate.state = .merged(target)
            return true
        }, create: {
            let window = Window(time, eager: eager, build: build)
            pending.append(window)
            return window
        })
        return PreparedRead(time: time.time, members: time.ensemble.count) { [range = time.time] read in
            try await source.evaluate(time: range, read: read)
        }
    }

    static func resolve(in batch: ReadBatch) {
        // Detach each level before expanding it. A builder may itself request
        // more hourly inputs without mutating the collection being traversed.
        while !batch.hourly.pending.isEmpty {
            let pending = batch.hourly.pending
            batch.hourly = HourlyPreparation()
            for window in pending {
                guard case .pending(let eager, let build) = window.state else { continue }
                let input = eager ? build(window.settings, batch) : batch.fallback { build(window.settings, batch) }
                window.state = .prepared(input)
            }
        }
    }

    private final class Window {
        enum State {
            case pending(Bool, Build)
            case prepared(PreparedRead)
            case merged(Window)
            case cached(ProcessedData)
        }

        var settings: TimerangeDtAndSettings
        var state: State
        private var shared = false

        init(_ settings: TimerangeDtAndSettings, eager: Bool, build: @escaping Build) {
            state = .pending(eager, build)
            self.settings = settings
        }

        func include(_ other: TimerangeDtAndSettings, exact: Bool) -> Bool {
            let a = settings.range
            let b = other.range
            guard a.lowerBound <= b.upperBound, b.lowerBound <= a.upperBound, !exact || a == b else { return false }
            if settings.ensemble != other.ensemble {
                // A scalar current request can use the control member of a covering ensemble.
                // Never widen every member to accommodate an unrelated control window.
                if case .all = settings.ensemble, other.ensemble == .none, a.clamped(to: b) == b {
                    shared = true
                    return true
                }
                guard case .all = other.ensemble, settings.ensemble == .none, b.clamped(to: a) == a else { return false }
                settings = other
            } else {
                settings = settings.with(time: TimerangeDt(start: min(a.lowerBound, b.lowerBound), to: max(a.upperBound, b.upperBound), dtSeconds: settings.dtSeconds))
            }
            shared = true
            return true
        }

        func evaluate(time: TimerangeDt, read: PreparedRead.Evaluation) async throws -> DataAndUnit {
            let result: ProcessedData
            switch state {
            case .pending:
                throw ForecastApiError.generic(message: "Hourly graph has not been prepared")
            case .merged(let source):
                return try await source.evaluate(time: time, read: read)
            case .prepared(let input):
                guard shared else { return try await read(input) }
                result = try await input.get()
                state = .cached(result)
            case .cached(let data):
                result = data
            }
            return try read(result, time: time)
        }
    }
}
