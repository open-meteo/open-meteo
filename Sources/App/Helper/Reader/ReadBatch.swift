import OmFileIO

/// Owned by the task building one window. Each stage releases its planning
/// tables once the graph has bound the inputs needed for execution.
final class ReadBatch {
    var outputs: OutputPreparation
    var hourly = HourlyPreparation()
    let native: NativePreparation
    private(set) var eager = true

    init(limiter: LimitedConcurrencyExecutor = .init(maxConcurrency: 8), multipleLocations: Bool = false,
         schedule: SpatialSchedule? = nil, windowEnd: Int = 0) {
        outputs = OutputPreparation(multipleLocations: multipleLocations)
        let spatial = multipleLocations || schedule != nil ? SpatialReadPlanner(schedule: schedule, windowEnd: windowEnd) : nil
        native = NativePreparation(limiter: limiter, spatial: spatial)
    }

    func fallback<T>(_ build: () -> T) -> T {
        let previous = eager
        eager = false
        defer { eager = previous }
        return build()
    }

    func register(time: TimerangeDt, members: Int = 1, makeRead: @escaping NativeRead.Prepare) -> NativeRead {
        native.register(time: time, members: members, eager: eager, makeRead: makeRead)
    }

    func prepare() async throws {
        outputs.finish()
        HourlyPreparation.resolve(in: self)
        try await native.prepare()
    }
}

/// Most variables have one time window. Keep it inline in the dictionary and
/// allocate additional storage only for disjoint requests. A later request can
/// bridge several windows, leaving their existing consumers linked to the target.
struct ReadWindows<Element: AnyObject> {
    private var first: Element?
    private var additional = [Element]()

    mutating func resolve(include: (Element) -> Bool, merge: (Element, Element) -> Bool, create: () -> Element) -> Element {
        guard let first else {
            let value = create()
            self.first = value
            return value
        }
        var target = include(first) ? first : nil
        for i in additional.indices.reversed() {
            let candidate = additional[i]
            guard include(candidate) else { continue }
            if let target {
                if merge(candidate, target) { additional.remove(at: i) }
            } else {
                target = candidate
            }
        }
        if let target { return target }
        let value = create()
        additional.append(value)
        return value
    }
}
