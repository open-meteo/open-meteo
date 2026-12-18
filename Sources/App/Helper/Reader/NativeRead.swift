import OmFileIO

/// The table holds the reader identity until sealing, so a short-lived reader's
/// address cannot be reused by another model. Readers own no batch state.
final class NativePreparation {
    private var plans = [ObjectIdentifier: (reader: AnyObject, plan: AnyObject)]()
    private let limiter: LimitedConcurrencyExecutor
    let spatial: SpatialReadPlanner?
    private var pending = [NativeRead]()

    init(limiter: LimitedConcurrencyExecutor, multipleLocations: Bool) {
        self.limiter = limiter
        spatial = multipleLocations ? SpatialReadPlanner() : nil
    }

    func plan<D, V>(for reader: GenericReaderCached<D, V>) -> GenericReaderCached<D, V>.ReaderPreparation {
        let id = ObjectIdentifier(reader)
        if let existing = plans[id]?.plan as? GenericReaderCached<D, V>.ReaderPreparation {
            return existing
        }
        let plan = GenericReaderCached<D, V>.ReaderPreparation()
        plans[id] = (reader, plan)
        return plan
    }

    func register(time: TimerangeDt, members: Int = 1, eager: Bool = true, makeRead: @escaping NativeRead.Prepare) -> NativeRead {
        let input = NativeRead(time: time, members: members, eager: eager, limiter: limiter, makeRead: makeRead)
        pending.append(input)
        return input
    }

    func prepare() async throws {
        plans.removeAll()
        defer { pending.removeAll() }
        try await spatial?.prepare(in: self, limiter: limiter)
        pending.removeAll { !$0.needsPreparation }
        guard !pending.isEmpty else { return }
        if pending.count == 1 {
            try await pending[0].prepare()
            return
        }

        // Refill each available slot immediately. Bind completed plans in request order
        // so that reads consumed together are likely to execute in the same batch.
        try await withThrowingTaskGroup(of: (Int, NativeRead.Decode).self) { group in
            for (index, input) in pending.enumerated() {
                if index >= limiter.maxConcurrency, let (i, decode) = try await group.next() {
                    pending[i].bind(decode)
                }
                try Task.checkCancellation()
                let job = try input.job()
                group.addTask { (index, try await job.open()) }
            }
            while let (i, decode) = try await group.next() { pending[i].bind(decode) }
        }
        for start in stride(from: 0, to: pending.count, by: limiter.maxConcurrency) {
            let end = min(pending.count, start + limiter.maxConcurrency)
            if end - start > 1 { try DecodeBatch.bind(pending[start..<end]) }
        }
    }
}

/// Start a bounded group on first demand. An individual consumer takes ownership of
/// its result. Only shared NativeReads retain decoded data after consumption.
private final class DecodeBatch {
    let operations: [NativeRead.Decode]
    private var results: [[Float]?] = []

    private init(_ inputs: ArraySlice<NativeRead>) throws {
        operations = try inputs.map { try $0.decodeOperation() }
    }

    static func bind(_ inputs: ArraySlice<NativeRead>) throws {
        let batch = try DecodeBatch(inputs)
        for (index, input) in inputs.enumerated() { input.bindGroup(batch, index) }
    }

    func take(_ index: Int, limiter: LimitedConcurrencyExecutor) async throws -> [Float] {
        if results.isEmpty {
            var values = [[Float]?](repeating: nil, count: operations.count)
            try await withThrowingTaskGroup(of: (Int, [Float]).self) { group in
                for (i, operation) in operations.enumerated() {
                    group.addTask { (i, try await NativeRead.decode(operation, limiter: limiter)) }
                }
                while let (i, data) = try await group.next() { values[i] = data }
            }
            results = values
        }
        guard let data = results[index] else {
            throw ForecastApiError.generic(message: "Decode result already consumed")
        }
        results[index] = nil
        return data
    }
}

/// Merging happens before any file lookup. Existing consumers keep their original time window.
final class NativeRead {
    typealias Decode = @Sendable () async throws -> [Float]
    typealias Prepare = @Sendable (TimerangeDt, Int) async throws -> Decode

    struct Job: Sendable {
        let time: TimerangeDt
        let members: Int
        let prepare: Prepare
        let limiter: LimitedConcurrencyExecutor

        func open() async throws -> Decode {
            // Release the opening permit before handing the operation to the consumer.
            try await limiter.execute {
                try Task.checkCancellation()
                return try await prepare(time, members)
            }
        }
    }

    fileprivate static func decode(_ operation: @escaping Decode, limiter: LimitedConcurrencyExecutor) async throws -> [Float] {
        try await limiter.execute {
            try Task.checkCancellation()
            return try await operation()
        }
    }

    private enum State {
        case pending(Prepare)
        case prepared(Decode)
        case grouped(DecodeBatch, Int)
        case cached([Float])
        case merged(NativeRead)
        case spatial([SpatialReadPlanner.Part])
    }

    private let limiter: LimitedConcurrencyExecutor
    private var state: State
    private(set) var time: TimerangeDt
    private(set) var eager: Bool
    private var shared: Bool
    private let members: Int

    init(time: TimerangeDt, members: Int, eager: Bool, limiter: LimitedConcurrencyExecutor, makeRead: @escaping Prepare) {
        self.limiter = limiter
        self.time = time
        self.members = members
        self.shared = members > 1
        self.eager = eager
        self.state = .pending(makeRead)
    }

    func include(_ range: TimerangeDt, eager: Bool) {
        let start = min(time.range.lowerBound, range.range.lowerBound)
        let end = max(time.range.upperBound, range.range.upperBound)
        time = TimerangeDt(start: start, to: end, dtSeconds: time.dtSeconds)
        self.eager = self.eager || eager
        shared = true
    }

    func merge(into target: NativeRead) {
        target.include(time, eager: eager)
        state = .merged(target)
    }

    var needsPreparation: Bool {
        if case .pending = state { return eager }
        return false
    }

    func job() throws -> Job {
        guard case .pending(let makeRead) = state else {
            throw ForecastApiError.generic(message: "Expected pending native read")
        }
        return Job(time: time, members: members, prepare: makeRead, limiter: limiter)
    }

    func bind(_ decode: @escaping Decode) {
        state = .prepared(decode)
    }

    func decodeOperation() throws -> Decode {
        guard case .prepared(let operation) = state else {
            throw ForecastApiError.generic(message: "Expected prepared native read")
        }
        return operation
    }

    fileprivate func bindGroup(_ batch: DecodeBatch, _ index: Int) {
        state = .grouped(batch, index)
    }

    func prepare() async throws {
        bind(try await job().open())
    }

    func retainDecodedBlock() { shared = true }

    func bindSpatial(_ parts: [SpatialReadPlanner.Part]) {
        state = .spatial(parts)
    }

    func decodedBlock() async throws -> [Float] {
        let data: [Float]
        switch state {
        case .merged, .spatial:
            throw ForecastApiError.generic(message: "Expected a native block")
        case .pending:
            try await prepare()
            return try await decodedBlock()
        case .prepared(let decode):
            data = try await Self.decode(decode, limiter: limiter)
            if shared { state = .cached(data) }
        case .grouped(let batch, let index):
            data = try await batch.take(index, limiter: limiter)
            // Detach after consumption. A repeated single-use read needs only
            // its own operation, so it need not keep the whole group alive.
            state = shared ? .cached(data) : .prepared(batch.operations[index])
        case .cached(let values):
            data = values
        }
        return data
    }

    func get(time requested: TimerangeDt, member: Int = 0) async throws -> [Float] {
        guard member >= 0, member < members else {
            throw ForecastApiError.generic(message: "Invalid prepared ensemble member")
        }
        if case .merged(let target) = state {
            return try await target.get(time: requested, member: member)
        }
        let indices = requested.toIndexTime()
        let window = time.toIndexTime()
        if case .spatial(let parts) = state {
            guard indices.lowerBound >= window.lowerBound, indices.upperBound <= window.upperBound else {
                throw ForecastApiError.generic(message: "Invalid spatial time range")
            }
            let relative = (indices.lowerBound - window.lowerBound)..<(indices.upperBound - window.lowerBound)
            var data = [Float](repeating: .nan, count: indices.count)
            for part in parts { try await part.copy(member: member, window: relative, into: &data) }
            return data
        }
        let data = try await decodedBlock()
        if requested == time && members == 1 { return data }
        let offset = member * window.count + (indices.lowerBound - window.lowerBound)
        guard indices.lowerBound >= window.lowerBound, indices.upperBound <= window.upperBound,
              offset >= 0, offset <= data.count, indices.count <= data.count - offset else {
            throw ForecastApiError.generic(message: "Prepared read outside source time range")
        }
        return Array(data[offset..<(offset + indices.count)])
    }
}
