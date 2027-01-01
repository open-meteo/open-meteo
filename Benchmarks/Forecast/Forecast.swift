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
    setenv("CACHE_FILE", path + "cache.bin", 1)
    setenv("CACHE_SIZE", "4MB", 1)
    setenv("BLOCK_SIZE", "64KB", 1)
    atexit {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            print("Failed to remove forecast fixtures: \(error)")
        }
    }
    return path
}()

#if os(macOS)
private let cycles = BenchmarkMetric.custom("CPU cycles")
#endif

private enum Pass: CaseIterable {
    case timing, diagnostics

    var suffix: String { self == .timing ? "" : ".diagnostics" }

    func configuration(batch: Bool) -> Benchmark.Configuration {
        switch self {
        case .timing:
            var metrics: [BenchmarkMetric] = [.cpuTotal, .wallClock, .instructions]
            #if os(macOS)
            metrics.append(cycles)
            #endif
            var thresholds = Dictionary(uniqueKeysWithValues: metrics.map { ($0, BenchmarkThresholds.none) })
            thresholds[.instructions] = .init(relative: [.p50: 3])
            // Shared CI runners have more scheduling noise than variation in allocation counts.
            thresholds[.cpuTotal] = .init(relative: [.p50: 15])
            // The Markdown report calculates percentage changes from rounded display values.
            return .init(metrics: metrics, timeUnits: .nanoseconds, units: [.instructions: .count],
                         warmupIterations: 10, scalingFactor: batch ? .kilo : .one,
                         maxDuration: .seconds(3), maxIterations: 10_000, thresholds: thresholds)
        case .diagnostics:
            var metrics: [BenchmarkMetric] = [.mallocCountTotal, .mallocBytesCount, .peakMemoryResident] + BenchmarkMetric.arc
            #if os(macOS)
            metrics.append(.syscalls)
            #elseif os(Linux)
            metrics += [.readSyscalls, .writeSyscalls]
            #endif
            var thresholds = Dictionary(uniqueKeysWithValues: metrics.map { ($0, BenchmarkThresholds.none) })
            thresholds[.mallocCountTotal] = .init(relative: [.p50: 10])
            thresholds[.mallocBytesCount] = .init(relative: [.p50: 5])
            return .init(metrics: metrics, warmupIterations: 10, maxDuration: .seconds(1),
                         maxIterations: 1000, thresholds: thresholds)
        }
    }
}

let benchmarks: @Sendable () -> Void = {
    for pass in Pass.allCases {
        for workload in ForecastBenchmarkQuery.Workload.allCases {
            // The smallest Swift Benchmark batch above one is 1,000 operations.
            let batch = workload == .resolveFields || workload == .typedLookup || workload == .cachedLookup || workload == .remoteCachedLookup || workload == .splitter
            Benchmark(workload.rawValue + pass.suffix, configuration: pass.configuration(batch: batch)) { (benchmark: Benchmark, query: ForecastBenchmarkQuery) in
                // Unbatched samples reopen one reader. Exclude eviction from both passes.
                if workload == .uncachedLookup || workload == .remoteUncachedLookup {
                    try await query.evictReader()
                    benchmark.startMeasurement()
                }
                #if os(macOS)
                let start = pass == .timing ? try processCycles() : 0
                #endif
                for _ in benchmark.scaledIterations {
                    switch workload {
                    case .berlinBestMatch, .newYorkBestMatch: blackHole(try await query.constructBestMatch())
                    case .berlin, .derived, .dni15min: blackHole(try await query.read())
                    case .distributed, .nearby: blackHole(try await query.readLocations())
                    case .concurrent: blackHole(try await query.readConcurrent())
                    case .daily: blackHole(try await query.readDaily())
                    case .sameChunk: blackHole(try await query.readConcurrentSameChunk())
                    case .resolveFields: blackHole(query.resolveFields())
                    case .splitter: blackHole(try await query.readChunks())
                    case .typedLookup: try await query.typedLookup()
                    case .cachedLookup, .uncachedLookup: try await query.localLookup()
                    case .remoteCachedLookup, .remoteUncachedLookup: try await query.remoteLookup()
                    case .concurrentLookup: try await query.concurrentLookup()
                    case .listObjectsXML: blackHole(try await query.listObjectsXML())
                    }
                }
                #if os(macOS)
                if pass == .timing {
                    let end = try processCycles()
                    if end > start { benchmark.measurement(cycles, Int(end - start)) }
                }
                #endif
            } setup: {
                try await ForecastBenchmarkQuery(directory: fixturePath, workload: workload)
            }
        }

        for workload in SolarBenchmark.Workload.allCases {
            let configuration = pass.configuration(batch: workload != .inPlace1024)
            Benchmark(workload.rawValue + pass.suffix, configuration: configuration) { (benchmark: Benchmark, solar: SolarBenchmark) in
                // Give each operation its own gapped buffer before timing, avoiding copies on mutation.
                var inputs = workload == .interpolate ? [] : benchmark.scaledIterations.map { _ in solar.gapped() }
                benchmark.startMeasurement()
                #if os(macOS)
                let start = pass == .timing ? try processCycles() : 0
                #endif
                if workload == .interpolate {
                    for _ in benchmark.scaledIterations {
                        blackHole(solar.interpolate())
                    }
                } else {
                    for index in inputs.indices {
                        solar.interpolateInPlace(&inputs[index])
                    }
                    blackHole(inputs)
                }
                #if os(macOS)
                if pass == .timing {
                    let end = try processCycles()
                    if end > start { benchmark.measurement(cycles, Int(end - start)) }
                }
                #endif
                benchmark.stopMeasurement()
            } setup: {
                try SolarBenchmark(workload: workload)
            }
        }
    }
}
