import Foundation
import OmFileIO


/** Actor isolation to calculate ensemble mean and spread for a single timestep */
actor EnsembleMeanCalculator {
    fileprivate var variablesAndStats: [(any GenericVariable, (any GenericVariable)?, ArrayMeanStdDevSampler)] = []
    
    func ingest(variable: any GenericVariable, spreadVariable: (any GenericVariable)?, data: [Float]) async {
        guard let stats = variablesAndStats.first(where: {$0.0.omFileName == variable.omFileName}) else {
            let stats = ArrayMeanStdDevSampler(isDirection: variable.interpolation.isDirection)
            await stats.ingest(data)
            variablesAndStats.append((variable, spreadVariable, stats))
            return
        }
        await stats.2.ingest(data)
    }
    
    func calculateAndWrite(to writer: OmSpatialTimestepWriter) async throws {
        for (variable, spreadVariable, sampler) in variablesAndStats {
            try await writer.write(member: 0, variable: variable, data: sampler.means)
            if let spreadVariable = spreadVariable {
                try await writer.write(member: 0, variable: spreadVariable, data: sampler.standardDeviation)
            }
        }
    }
}

/** Actor isolation to calculate ensemble mean and spread for multiple timesteps */
actor EnsembleMeanCalculatorMultistep {
    var calculators: [(Timestamp, EnsembleMeanCalculator)] = []
    
    func ingest(time: Timestamp, variable: any GenericVariable, spreadVariable: (any GenericVariable)?, data: [Float]) async {
        guard let calculator = calculators.first(where: {$0.0 == time}) else {
            let calculator = EnsembleMeanCalculator()
            await calculator.ingest(variable: variable, spreadVariable: spreadVariable, data: data)
            calculators.append((time, calculator))
            return
        }
        await calculator.1.ingest(variable: variable, spreadVariable: spreadVariable, data: data)
    }
    
    func calculateAndWrite(to writer: OmSpatialMultistepWriter) async throws {
        for calculator in calculators {
            try await calculator.1.calculateAndWrite(to: writer.getWriter(time: calculator.0))
        }
    }
}



/// Circular mean and spread of directions in degrees, calculated from the sums of their sine and cosine.
enum DirectionStatistics {
    /// Mean direction from 0 to 360°. NaN if any member is missing.
    static func mean(sinSum: Float, cosSum: Float) -> Float {
        let degrees = atan2(sinSum, cosSum).radiansToDegrees
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// Standard deviation in degrees using the Yamartino method. It only needs running sums and stays finite for opposing directions.
    /// Scaled to a sample standard deviation to match the spread of other variables. NaN for a single member or if any member is missing.
    static func spread(sinSum: Float, cosSum: Float, count: Int) -> Float {
        let n = Float(count)
        let variance = 1 - (sinSum * sinSum + cosSum * cosSum) / (n * n)
        // `max` would turn NaN into 0
        guard count > 1, !variance.isNaN else {
            return .nan
        }
        let epsilon = sqrt(min(max(variance, 0), 1))
        let sigma = asin(epsilon) * (1 + 0.1547 * epsilon * epsilon * epsilon)
        return sigma.radiansToDegrees * sqrt(n / (n - 1))
    }
}

/// Calculate mean and std dev for individual indices of multiple arrays
/// Streams data from 20-50 ensemble members
/// Welford's algorithm. Directions use circular statistics instead.
actor ArrayMeanStdDevSampler {
    private(set) var count: Int = 0
    private let isDirection: Bool
    private final class Storage {
        /// Sum of sines for directions.
        var means: [Float] = []
        /// Sum of squares of differences from the current mean. Sum of cosines for directions.
        var m2s: [Float] = []
    }

    private let storage = Storage()

    init(isDirection: Bool = false) {
        self.isDirection = isDirection
    }

    var means: [Float] {
        guard isDirection else {
            return storage.means
        }
        return zip(storage.means, storage.m2s).map { DirectionStatistics.mean(sinSum: $0, cosSum: $1) }
    }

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
        let isDirection = isDirection
        // The caller owns all buffers for this call; child tasks read shared input and update disjoint ranges.
        nonisolated(unsafe) let meansPointer = means
        nonisolated(unsafe) let m2Pointer = m2s
        let workers = min(nConcurrent, valueCount)
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<workers {
                let lower = valueCount * worker / workers
                let upper = valueCount * (worker + 1) / workers
                group.addTask {
                    if isDirection {
                        for i in lower..<upper {
                            let radians = values[i].degreesToRadians
                            meansPointer[i] += sin(radians)
                            m2Pointer[i] += cos(radians)
                        }
                        return
                    }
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
        guard isDirection else {
            return storage.m2s.map { sqrt($0 / Float(count - 1)) }
        }
        return zip(storage.means, storage.m2s).map { DirectionStatistics.spread(sinSum: $0, cosSum: $1, count: count) }
    }
}
