import Foundation
import OmFileIO


/** Actor isolation to calculate ensemble mean and spread for a single timestep */
actor EnsembleMeanCalculator {
    private var samplers: [WeatherField.StorageKey: ArrayMeanStdDevSampler] = [:]
    private var variables: [WeatherField] = []

    func ingest(variable: WeatherField, data: [Float]) async {
        let key = variable.storageKey
        if let sampler = samplers[key] {
            await sampler.ingest(data)
            return
        }
        let sampler = ArrayMeanStdDevSampler()
        // Register before suspension so concurrent members share the same sampler.
        samplers[key] = sampler
        variables.append(variable)
        await sampler.ingest(data)
    }

    func calculateAndWrite(to writer: OmSpatialTimestepWriter) async throws {
        for variable in variables {
            guard let sampler = samplers[variable.storageKey] else { continue }
            try await writer.write(member: 0, variable: variable, data: sampler.means)
            try await writer.write(member: 0, variable: variable.ensemble(isSpread: true), data: sampler.standardDeviation)
        }
    }
}

/// Calculate mean and std dev for individual indices of multiple arrays
/// Streams data from 20-50 ensemble members
/// Welford's algorithm
actor ArrayMeanStdDevSampler {
    private(set) var count: Int = 0
    private final class Storage {
        var means: [Float] = []
        /// Sum of squares of differences from the current mean.
        var m2s: [Float] = []
    }

    private let storage = Storage()

    var means: [Float] { storage.means }

    /// Callers await each member's ingestion before submitting the next member.
    func ingest(_ values: [Float], nConcurrent: Int = 4) async {
        precondition(nConcurrent > 0)
        let storage = storage
        if storage.means.isEmpty {
            storage.means = Array(repeating: 0, count: values.count)
            storage.m2s = Array(repeating: 0, count: values.count)
        }
        precondition(values.count == storage.means.count, "Input array must have \(storage.means.count) elements")
        count += 1
        await processConcurrent(values, valueCount: values.count, means: &storage.means, m2s: &storage.m2s, nConcurrent: nConcurrent)
    }

    private func processConcurrent(_ values: UnsafePointer<Float>, valueCount: Int, means: UnsafeMutablePointer<Float>, m2s: UnsafeMutablePointer<Float>, nConcurrent: Int) async {
        let n = Float(count)
        // The caller owns all buffers for this call; child tasks read shared input and update disjoint ranges.
        nonisolated(unsafe) let meansPointer = means
        nonisolated(unsafe) let m2Pointer = m2s
        let workers = min(nConcurrent, valueCount)
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<workers {
                let lower = valueCount * worker / workers
                let upper = valueCount * (worker + 1) / workers
                group.addTask {
                    for i in lower..<upper {
                        let x = values[i]
                        let delta = x - meansPointer[i]
                        meansPointer[i] += delta / n
                        let delta2 = x - meansPointer[i]
                        m2Pointer[i] += delta * delta2
                    }
                }
            }
            await group.waitForAll()
        }
    }

    /// Per-element standard deviation (sample stddev).
    var standardDeviation: [Float] {
        storage.m2s.map { sqrt($0 / Float(count - 1)) }
    }
}
