import OmFileIO
import Testing
@testable import App

@Suite struct GenericReaderCachedReleaseTests {
    private let start = Timestamp(2026, 12, 15)

    @Test func simultaneousPlansOnOneReaderAreIndependent() async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let cache = GenericReaderCached(reader: raw)
        let source = Source()
        let first = ReadBatch()
        let second = ReadBatch()
        let short = TimerangeDt(start: start, nTime: 1, dtSeconds: 3600)
        let long = TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)
        let a = source.plan(short.toSettings(), cache: cache, in: first)
        let b = source.plan(long.toSettings(), cache: cache, in: second)
        try await second.prepare()
        try await first.prepare()
        #expect(await source.prepared == [long, short])
        #expect(try await a.get(time: short) == [0])
        #expect(try await b.get(time: long) == [0, 1, 2])
    }

    @Test func overlappingAndBridgedWindowsShareOneDecode() async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let cache = GenericReaderCached(reader: raw)
        let context = ReadBatch()
        let source = Source()
        let first = TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)
        let last = TimerangeDt(start: start.add(hours: 5), nTime: 3, dtSeconds: 3600)
        let bridge = TimerangeDt(start: start.add(hours: 2), nTime: 4, dtSeconds: 3600)
        let current = TimerangeDt(start: start.add(hours: 4), nTime: 1, dtSeconds: 3600)
        let a = source.plan(first.toSettings(), cache: cache, in: context)
        let b = source.plan(last.toSettings(), cache: cache, in: context)
        let c = source.plan(bridge.toSettings(), cache: cache, in: context)
        let d = source.plan(current.toSettings(), cache: cache, in: context)
        try await context.prepare()
        #expect(await source.prepared == [TimerangeDt(start: start, nTime: 8, dtSeconds: 3600)])
        #expect(await source.decodes == 0)
        #expect(try await d.get(time: current) == [4])
        #expect(try await a.get(time: first) == [0, 1, 2])
        #expect(try await c.get(time: bridge) == [2, 3, 4, 5])
        #expect(try await b.get(time: last) == [5, 6, 7])
        #expect(await source.decodes == 1)
    }

    @Test func singleConsumersStayUncachedAndIndependent() async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let cache = GenericReaderCached(reader: raw)
        let context = ReadBatch()
        let source = Source()
        let time = TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)
        let first = source.plan(time.toSettings(), cache: cache, in: context)
        for settings in [time.toSettings(ensembleMember: 1), time.toSettings(ensemble: .all(2)), time.toSettings(previousDay: 1), time.add(86400).toSettings()] {
            _ = source.plan(settings, cache: cache, in: context)
        }
        _ = source.plan(time.toSettings(), cache: GenericReaderCached(reader: raw), in: context)
        try await context.prepare()
        #expect(await source.prepared.count == 6)
        _ = try await first.get(time: time)
        _ = try await first.get(time: time)
        #expect(await source.decodes == 7)

        let next = ReadBatch()
        _ = source.plan(time.toSettings(), cache: cache, in: next)
        try await next.prepare()
        #expect(await source.prepared.count == 7)
    }

    @Test(arguments: [true, false])
    func fallbackOnlyOpensFilesWhenNeeded(gap: Bool) async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let context = ReadBatch()
        let source = Source()
        let cache = GenericReaderCached(reader: raw)
        let time = TimerangeDt(start: start, nTime: 2, dtSeconds: 3600)
        let mixed = PreparedRead.mix([false, true], in: context, prefetchAll: false, smooth: false) { primary in
            if primary {
                return PreparedRead(time: time) { DataAndUnit([2, gap ? .nan : 3], .metrePerSecond) }
            }
            let fallback = source.plan(time.toSettings(), cache: cache, in: context)
            return PreparedRead(time: time) { try await DataAndUnit(fallback.get(time: time), .metrePerSecond) }
        }
        try await context.prepare()
        #expect(await source.prepared.isEmpty)
        #expect(try await mixed?.getSingle().data == [2, gap ? 1 : 3])
        #expect(await source.decodes == (gap ? 1 : 0))
    }

    @Test func parallelOpensAndDecodesRespectLimitAndKeepOrder() async throws {
        let context = ReadBatch()
        let opens = ConcurrencyProbe()
        let decodes = ConcurrencyProbe()
        let time = TimerangeDt(start: start, nTime: 1, dtSeconds: 3600)
        let inputs = (0..<19).map { i in
            context.register(time: time) { _, _ in
                try await opens.run()
                return {
                    try await decodes.run()
                    return [Float(i)]
                }
            }
        }
        try await context.prepare()
        #expect(await opens.peak > 1)
        #expect(await opens.peak <= 8)
        #expect(await decodes.peak == 0)
        for i in inputs.indices.reversed() {
            #expect(try await inputs[i].get(time: time) == [Float(i)])
        }
        #expect(await decodes.peak > 1)
        #expect(await decodes.peak <= 8)
    }

    @Test func overlappingBatchesShareOpenAndDecodeSlots() async throws {
        let limiter = LimitedConcurrencyExecutor(maxConcurrency: 3)
        let probe = ConcurrencyProbe()
        let time = TimerangeDt(start: start, nTime: 1, dtSeconds: 3600)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for count in [1, 3, 7, 11] {
                group.addTask {
                    let batch = ReadBatch(limiter: limiter)
                    let inputs = (0..<count).map { _ in
                        batch.register(time: time) { _, _ in
                            try await probe.run()
                            return {
                                try await probe.run()
                                return [1]
                            }
                        }
                    }
                    try await batch.prepare()
                    for input in inputs { _ = try await input.get(time: time) }
                }
            }
            try await group.waitForAll()
        }
        #expect(await probe.peak <= 3)
        #expect(await probe.peak > 1)
        #expect(await probe.active == 0)
    }

    private actor ConcurrencyProbe {
        var active = 0
        var peak = 0

        func run() async throws {
            active += 1
            defer { active -= 1 }
            peak = max(active, peak)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func completeEnsembleSharesOneDecodeAcrossTimeWindows() async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let cache = GenericReaderCached(reader: raw)
        let source = Source()
        let batch = ReadBatch()
        let time = TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)
        let short = TimerangeDt(start: start.add(hours: 1), nTime: 1, dtSeconds: 3600)
        let first = source.plan(short.toSettings(ensemble: .all(3)), cache: cache, in: batch)
        let second = source.plan(time.toSettings(ensemble: .all(3)), cache: cache, in: batch)
        try await batch.prepare()
        #expect(await source.members == [3])
        #expect(try await first.get(time: short, member: 2) == [7])
        #expect(try await second.get(time: time, member: 0) == [0, 1, 2])
        #expect(try await second.get(time: time, member: 1) == [3, 4, 5])
        #expect(await source.decodes == 1)
    }

    @Test func separateMemberFilesExpandOnlyAtNativeRead() async throws {
        let raw = try await GenericReader<ReleaseFixtureDomain, Gfs013Variable>(domain: ReleaseFixtureDomain(), position: 0, options: GenericReaderOptions())
        let batch = ReadBatch()
        let time = TimerangeDt(start: start, nTime: 2, dtSeconds: 3600)
        let settings = time.toSettings(previousDay: 1, ensemble: .separateFiles(3))
        var files = [TimerangeDtAndSettings]()
        let input = raw.getPrepared(variable: .wind_u_component_10m, time: settings) { source in
            files.append(source)
            return batch.register(time: source.time) { _, _ in
                { [Float(source.ensembleMember), Float(source.ensembleMember + 10)] }
            }
        }
        #expect(files == (0..<3).map { time.toSettings(ensembleMember: $0, previousDay: 1) })
        try await batch.prepare()
        let result = try await input.get()
        #expect(result.data == [0, 10, 1, 11, 2, 12])
    }

    @Test func processedSubgridUsesAbsoluteCoordinatesAndContiguousTime() async throws {
        let time = TimerangeDt(start: start, nTime: 2, dtSeconds: 3600)
        let group = PreparedLocations()
        for y in 7...8 {
            for x in 4...5 {
                let base = Float(y * 100 + x * 10)
                let input = PreparedRead.source(time: time, members: 2) { member in
                    let value = base + Float(member * 2)
                    return DataAndUnit([value, value + 1], .celsius)
                }
                group.append(input, point: .init(x: x, y: y))
            }
        }
        let result = try await group.get()
        #expect(result.grid?.x == 4..<6)
        #expect(result.grid?.y == 7..<9)
        #expect(result.data == [740, 741, 742, 743, 750, 751, 752, 753, 840, 841, 842, 843, 850, 851, 852, 853])
        #expect(try result.series(x: 4, y: 8, member: 1) == [842, 843])
        #expect(throws: ForecastApiError.self) { try result.series(x: 6, y: 7, member: 0) }
        #expect(throws: ForecastApiError.self) { try result.series(location: 0, member: 2) }
        #expect(ProcessedData.Grid(points: [.init(x: 4, y: 7), .init(x: 5, y: 7), .init(x: 4, y: 8)]) == nil)
        #expect(ProcessedData.Grid(points: [.init(x: 4, y: 7), .init(x: 4, y: 7)]) == nil)
    }

    @Test func currentHourlyAndDailyShareProcessedWind() async throws {
        let source = WindSource()
        let hourly = VariableHourlyDeriver(reader: source, options: try GenericReaderOptions(), domainRegistry: .ncep_gfs013)
        let speed = try #require(ForecastVariable(rawValue: "wind_speed_10m"))
        let batch = ReadBatch()
        let now = TimerangeDt(start: Timestamp(9 * 3600), nTime: 1, dtSeconds: 3600)
        let hours = TimerangeDt(start: Timestamp(8 * 3600), nTime: 3, dtSeconds: 3600)
        let day = TimerangeDt(start: Timestamp(0), nTime: 1, dtSeconds: 86400)
        let current = try #require(hourly.getPrepared(variable: speed, time: now.toSettings(), in: batch))
        let forecast = try #require(hourly.getPrepared(variable: speed, time: hours.toSettings(ensemble: .all(2)), in: batch))
        let mean = try #require(hourly.makeDailyAggregator().getPrepared(variable: .wind_speed_10m_mean, time: day.toSettings(ensemble: .all(2)), in: batch))
        try await batch.prepare()
        let full = TimerangeDt(start: Timestamp(0), nTime: 24, dtSeconds: 3600).toSettings(ensemble: .all(2))
        #expect(source.prepared == [full, full])
        #expect(source.reads == 0)
        #expect(try await current.get().data == [10])
        #expect(try await forecast.get().data == [9, 10, 11, 109, 110, 111])
        #expect(try await mean.get().data == [12.5, 112.5])
        // Both wind components are evaluated once per member across all three consumers.
        #expect(source.reads == 4)
    }

    private final class WindSource: GenericReaderProtocol {
        let modelLat: Float = 45
        let modelLon: Float = -75
        let modelElevation: ElevationOrSea = .sea
        let targetElevation: Float = 0
        let modelDtSeconds = 3600
        var prepared = [TimerangeDtAndSettings]()
        var reads = 0

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }

        func getPrepared(variable: Gfs013Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
            prepared.append(time)
            return PreparedRead.source(time: time.time, members: time.ensemble.count) { member in
                self.reads += 1
                let values = time.time.map { timestamp -> Float in
                    if variable == .wind_v_component_10m { return 0 }
                    return Float(member * 100 + timestamp.timeIntervalSince1970 / 3600 + 1)
                }
                return DataAndUnit(values, .metrePerSecond)
            }
        }
    }

    private actor Source {
        var prepared: [TimerangeDt] = []
        var members: [Int] = []
        var decodes = 0

        func open(_ range: TimerangeDt, count: Int) -> NativeRead.Decode {
            prepared.append(range)
            members.append(count)
            return { await self.decode(count: range.count * count) }
        }

        func decode(count: Int) -> [Float] {
            decodes += 1
            return (0..<count).map(Float.init)
        }

        nonisolated func plan(_ time: TimerangeDtAndSettings, cache: GenericReaderCached<ReleaseFixtureDomain, Gfs013Variable>, in context: ReadBatch) -> NativeRead {
            cache.preparation(in: context).resolve(variable: .wind_u_component_10m, time: time, eager: context.eager) {
                context.register(time: time.time, members: time.ensemble.count) { range, count in
                    await self.open(range, count: count)
                }
            }
        }
    }
}

private struct ReleaseFixtureDomain: GenericDomain {
    let domainRegistry = DomainRegistry.cmc_gem_rdps
    let domainRegistryStatic: DomainRegistry? = nil
    let grid: any Gridable = RegularGrid(nx: 1, ny: 1, latMin: 45, lonMin: -75, dx: 1, dy: 1)
    let dtSeconds = 3600
    let updateIntervalSeconds = 21600
    let masterTimeRange: Range<Timestamp>? = nil
    let omFileLength = 4
    let countEnsembleMember = 1
}
