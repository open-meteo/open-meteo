import Foundation
import Logging
import Testing
@testable import App

struct EnsembleTimeSeriesStatisticsTests {
    @Test(arguments: [3600, 10800])
    func conversionProbabilityUsesInterpolatedTimestepThreshold(dtSeconds: Int) {
        let threshold = Float(dtSeconds) / 3600 * 0.1
        var block = Array3DFastTime(nLocations: 2, nLevel: 4, nTime: 3)
        for member in 0..<4 {
            block[0, member, 1] = [Float(0), threshold / 2, threshold, threshold * 2][member]
            block[0, member, 2] = 0
            block[1, member, 0] = threshold
            block[1, member, 1] = member == 3 ? .nan : threshold
            block[1, member, 2] = member == 0 ? threshold : 0
        }
        let probability = block.precipitationProbability(dtSeconds: dtSeconds)
        #expect(probability[0].isNaN)
        #expect(probability[1] == 50)
        #expect(probability[2] == 0)
        #expect(probability[3] == 100)
        #expect(probability[4].isNaN)
        #expect(probability[5] == 25)
    }

    @Test func parallelSamplerPreservesMeanSpreadAndMissingValues() async {
        let sampler = ArrayMeanStdDevSampler()
        await sampler.ingest([1, 2, 3, 4, 5, 6, 7])
        #expect(await sampler.standardDeviation.allSatisfy { $0.isNaN })
        await sampler.ingest([3, 4, .nan, 6, 7, 8, 9])
        await sampler.ingest([5, 6, 7, 8, 9, 10, 11])
        let means = await sampler.means
        let spreads = await sampler.standardDeviation
        for i in means.indices {
            #expect(i == 2 ? means[i].isNaN : means[i] == Float(i + 3))
            #expect(i == 2 ? spreads[i].isNaN : spreads[i] == 2)
        }
    }

    /// Each row lists the directions of 3 members followed by the expected mean and spread
    private static let directions: [(members: [Float], mean: Float, spread: Float)] = [
        ([350, 0, 10], 0, 10),
        ([340, 350, 0], 350, 10),
        ([90, 100, 110], 100, 10),
        ([200, 200, 200], 200, 0),
        ([350, .nan, 10], .nan, .nan)
    ]

    private func expectDirections(means: [Float], spreads: [Float]) {
        for (i, expected) in Self.directions.enumerated() {
            guard !expected.mean.isNaN else {
                #expect(means[i].isNaN)
                #expect(spreads[i].isNaN)
                continue
            }
            // 0° and 360° are the same direction
            let difference = abs(means[i] - expected.mean)
            #expect(min(difference, 360 - difference) < 0.1)
            #expect((0...360).contains(means[i]))
            #expect(abs(spreads[i] - expected.spread) < 0.1)
        }
    }

    @Test func samplerUsesCircularStatisticsForDirections() async {
        let sampler = ArrayMeanStdDevSampler(isDirection: true)
        await sampler.ingest(Self.directions.map { $0.members[0] })
        #expect(await sampler.standardDeviation.allSatisfy { $0.isNaN })
        await sampler.ingest(Self.directions.map { $0.members[1] })
        await sampler.ingest(Self.directions.map { $0.members[2] })
        expectDirections(means: await sampler.means, spreads: await sampler.standardDeviation)
    }

    @Test func directionSpreadIsFiniteForOpposingDirections() async {
        let sampler = ArrayMeanStdDevSampler(isDirection: true)
        await sampler.ingest([0, 90])
        await sampler.ingest([180, 270])
        // Infinite or very large values would be stored as NaN
        #expect(await sampler.standardDeviation.allSatisfy { $0 > 90 && $0 < 180 })
    }

    @Test func conversionStatisticsUseCircularStatisticsForDirections() async throws {
        let domain = StatisticsTestDomain()
        let time = TimerangeDt(start: Timestamp(2026, 11, 17), nTime: Self.directions.count, dtSeconds: domain.dtSeconds)
        let writer = try OmEnsembleStatisticsWriter(domain: domain, variable: EcmwfWaveVariable.wave_direction, time: time, chunkLocations: 17)
        var block = Array3DFastTime(nLocations: 17 * 2, nLevel: 3, nTime: time.count)
        for location in 0..<block.nLocations {
            for member in 0..<3 {
                for t in 0..<time.count {
                    block[location, member, t] = Self.directions[t].members[member]
                }
            }
        }
        try writer.write(data: block, yCount: 2, xCount: 17)
        let outputs = try await writer.finalise()
        let means = try await outputs[0].reader.read()
        let spreads = try await outputs[1].reader.read()
        expectDirections(means: Array(means.suffix(time.count)), spreads: Array(spreads.suffix(time.count)))
    }

    @Test func spatialWriterUsesCircularStatisticsForDirections() async throws {
        let domain = StatisticsTestDomain(domainRegistry: .ecmwf_ifs01_ensemble)
        let time = Timestamp(2026, 11, 17)
        let writer = OmSpatialTimestepWriter(domain: domain, run: time, time: time, storeOnDisk: false, realm: nil, logger: Logger(label: "test"), ensembleMeanDomain: StatisticsTestDomain())
        for member in 0..<3 {
            let data = (0..<17 * 2).map { Self.directions[$0 % Self.directions.count].members[member] }
            try await writer.write(member: member, variable: EcmwfWaveVariable.wave_direction, data: data)
        }
        let outputs = try await writer.finalise().filter { $0.domain.domainRegistry == .ecmwf_ifs01_ensemble_mean }
        let mean = try #require(outputs.first { $0.variable.omFileName.file == "wave_direction" })
        let spread = try #require(outputs.first { $0.variable.omFileName.file == "wave_direction_spread" })
        expectDirections(means: try await mean.reader.read(), spreads: try await spread.reader.read())
    }

    @Test(arguments: [false, true])
    func conversionStatisticsStreamSpatialBlocksToTimeFastFiles(includeMean: Bool) async throws {
        let domain = StatisticsTestDomain()
        let time = TimerangeDt(start: Timestamp(2026, 11, 17), nTime: 4, dtSeconds: domain.dtSeconds)
        let ensembleDomain = StatisticsTestDomain(domainRegistry: .ecmwf_ifs01_ensemble)
        let writer = try OmEnsembleStatisticsWriter(domain: includeMean ? domain : nil, variable: EcmwfVariable.precipitation, time: time, chunkLocations: 8, probabilityDomain: ensembleDomain)
        for y in 0..<2 {
            for x in stride(from: 0, to: 17, by: 8) {
                let count = min(8, 17 - x)
                var block = Array3DFastTime(nLocations: count, nLevel: 3, nTime: 4)
                for location in 0..<count {
                    for member in 0..<3 {
                        for t in 0..<4 {
                            let i = ((y * 17 + x + location) * 4) + t
                            block[location, member, t] = i == 5 && member == 1 ? .nan : Float(i % 100 + 2 * member)
                        }
                    }
                }
                try writer.write(data: block, yCount: 1, xCount: count)
            }
        }
        let outputs = try await writer.finalise()
        #expect(outputs.map { $0.variable.omFileName.file } == (includeMean ? ["precipitation", "precipitation_spread", "precipitation_probability"] : ["precipitation_probability"]))
        for output in outputs {
            let isProbability = output.variable.omFileName.file == "precipitation_probability"
            #expect(output.domain.domainRegistry == (isProbability ? .ecmwf_ifs01_ensemble : .ecmwf_ifs01_ensemble_mean))
            #expect(output.member == 0)
            #expect(output.time == time)
            #expect(output.reader.getDimensions() == [2, 17, 4])
            #expect(output.reader.getChunkDimensions() == [1, 8, 4])
            let values = try await output.reader.read()
            for i in values.indices {
                if i == 5 {
                    #expect(values[i].isNaN)
                } else {
                    let expected: Float = isProbability ? (i % 100 == 0 ? 200 / 3 : 100) :
                        output.variable.omFileName.file.hasSuffix("_spread") ? 2 : Float(i % 100 + 2)
                    #expect(abs(values[i] - expected) < 0.6)
                }
            }
        }
    }
}

private struct StatisticsTestDomain: GenericDomain {
    var countEnsembleMember: Int { domainRegistry == .ecmwf_ifs01_ensemble ? 51 : 1 }
    var grid: any Gridable { RegularGrid(nx: 17, ny: 2, latMin: 0, lonMin: 0, dx: 0.1, dy: 0.1) }
    var domainRegistry: DomainRegistry = .ecmwf_ifs01_ensemble_mean
    var domainRegistryStatic: DomainRegistry? { nil }
    var dtSeconds: Int { 10800 }
    var updateIntervalSeconds: Int { 21600 }
    var masterTimeRange: Range<Timestamp>? { nil }
    var omFileLength: Int { 104 }
}
