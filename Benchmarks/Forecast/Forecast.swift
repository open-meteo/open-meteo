import App
import Benchmark
import Foundation

#if os(macOS)
import Darwin

/// Count the whole process because async reads can resume on another thread.
private func processCycles() throws -> UInt64 {
    var usage = rusage_info_current()
    let status = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
        }
    }
    guard status == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    return usage.ri_cycles
}
#endif

// Standalone profiling runs multiple cases in one process. The file system keeps its
// root and open files for that lifetime, so all cases must use the same directory.
private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
private let fixturePath: String = {
    let path = directory.path + "/"
    setenv("DATA_DIRECTORY", path, 1)
    unsetenv("DATA_RUN_DIRECTORY")
    unsetenv("DATA_SPATIAL_DIRECTORY")
    unsetenv("REMOTE_DATA_DIRECTORY")
    unsetenv("DATA_READ_BACKEND")
    atexit {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            print("Failed to remove forecast fixtures: \(error)")
        }
    }
    return path
}()

let benchmarks: @Sendable () -> Void = {
    var counters = BenchmarkMetric.arc
    #if os(macOS)
    counters.append(.syscalls)
    let cycles = BenchmarkMetric.custom("CPU cycles")
    counters.append(cycles)
    #elseif os(Linux)
    counters += [.readSyscalls, .writeSyscalls]
    #endif
    let metrics: [BenchmarkMetric] = [.cpuTotal, .instructions, .mallocCountTotal, .mallocBytesCount, .peakMemoryResident, .wallClock]
    // Report diagnostic counters without applying Benchmark's default regression thresholds.
    var thresholds = Dictionary(uniqueKeysWithValues: counters.map { ($0, BenchmarkThresholds.none) })
    thresholds[.wallClock] = BenchmarkThresholds.none
    thresholds[.peakMemoryResident] = BenchmarkThresholds.none
    thresholds[.instructions] = .init(relative: [.p50: 3])
    thresholds[.mallocCountTotal] = .init(relative: [.p50: 5])
    thresholds[.mallocBytesCount] = .init(relative: [.p50: 5])
    // Shared CI runners have more scheduling noise than variation in allocation counts.
    thresholds[.cpuTotal] = .init(relative: [.p50: 15])
    let configuration = Benchmark.Configuration(
        metrics: metrics + counters, warmupIterations: 10, maxDuration: .seconds(3), maxIterations: 10_000,
        thresholds: thresholds
    )

    for workload in ForecastBenchmarkQuery.Workload.allCases {
        Benchmark(workload.rawValue, configuration: configuration) { (benchmark: Benchmark, query: ForecastBenchmarkQuery) in
            #if os(macOS)
            let start = try processCycles()
            #endif
            switch workload {
            case .berlin, .derived, .dni15min: blackHole(try await query.read())
            case .distributed, .nearby: blackHole(try await query.readLocations())
            case .concurrent: blackHole(try await query.readConcurrent())
            case .daily: blackHole(try await query.readDaily())
            case .sameChunk: blackHole(try await query.readConcurrentSameChunk())
            case .splitter: blackHole(try await query.readChunks())
            case .cachedLookup: try await query.cachedLookup()
            case .concurrentLookup: try await query.concurrentLookup()
            case .directoryContents: blackHole(try await query.directoryContents())
            }
            #if os(macOS)
            let end = try processCycles()
            if end > start {
                benchmark.measurement(cycles, Int(end - start))
            }
            #endif
        } setup: {
            try await ForecastBenchmarkQuery(directory: fixturePath, workload: workload)
        }
    }

    for workload in SolarBenchmark.Workload.allCases {
        Benchmark(workload.rawValue, configuration: configuration) { (benchmark: Benchmark, solar: SolarBenchmark) in
            let inPlace = workload != .interpolate
            // Restore all missing quarter-hours before timing so no iteration can take the no-gaps fast path.
            var values = inPlace ? solar.gapped() : []
            benchmark.startMeasurement()
            #if os(macOS)
            let start = try processCycles()
            #endif
            if inPlace {
                solar.interpolateInPlace(&values)
            } else {
                values = solar.interpolate()
            }
            blackHole(values)
            #if os(macOS)
            let end = try processCycles()
            if end > start {
                benchmark.measurement(cycles, Int(end - start))
            }
            #endif
            benchmark.stopMeasurement()
        } setup: {
            try SolarBenchmark(workload: workload)
        }
    }
}
