import Foundation
import OmFileFormat
import OmFileIO
import Testing
import Vapor
@testable import App

@Suite struct GenericReaderMissingRunTests {
    private let run = Timestamp(1902, 1, 1, 6).toIsoDateTime()

    private func options(run: IsoDateTime? = nil) throws -> GenericReaderOptions {
        try GenericReaderOptions(run: run)
    }

    @Test(arguments: [true, false])
    func missingRunThrowsDuringInitialization(byCoordinates: Bool) async throws {
        let domain = RunFixtureDomain(availability: .missing)
        let options = try options(run: run)
        await #expect {
            if byCoordinates {
                _ = try await GenericReader<RunFixtureDomain, GemVariable>(domain: domain, lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options)
            } else {
                _ = try await GenericReader<RunFixtureDomain, GemVariable>(domain: domain, position: 0, options: options)
            }
        } throws: { error in
            guard case ForecastApiError.modelRunUnavailable(let model, let timestamp) = error else { return false }
            return model == domain.domainRegistry && timestamp == run.toTimestamp()
        }
    }

    @Test(arguments: [2, 3, 4])
    func preparedWindOwnsItsFilesIndependentlyOfReader(rank: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let level = rank == 3 ? 0 : 1
        let (hourly, local) = try await windReader(root: root, rank: rank, chunks: 1...2)
        let variable = try #require(ForecastVariable(rawValue: "wind_speed_10m"))
        let time = TimerangeDt(start: Timestamp(6 * 3600), nTime: 7, dtSeconds: 3600).toSettings(ensemble: rank == 3 ? .none : .all(2))
        let plan = try #require(await hourly.getPrepared(variable: variable, time: time))
        try FileManager.default.removeItem(at: root.appendingPathComponent("data"))
        await local.updateRecursivelyIfRequired(now: Timestamp.now().add(hours: 1))

        let result = try await plan.get().series(location: 0, member: level)
        #expect(result.dropLast() == [5, 5, 10, 10, 10, 10])
        #expect(result.last?.isNaN == true)
        #expect(try await hourly.getPrepared(variable: variable, time: time)?.get().data.onlyNaN() == true)
    }

    @Test(arguments: [2, 3, 4])
    func memberBatchPreservesPartialChunksAndMissingLevels(rank: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (hourly, _) = try await windReader(root: root, rank: rank, chunks: 1...2)
        let variable = try #require(ForecastVariable(rawValue: "wind_speed_10m"))
        let time = TimerangeDt(start: Timestamp(6 * 3600), nTime: 7, dtSeconds: 3600)
        let batch = ReadBatch()
        let plan = try #require(hourly.getPrepared(variable: variable, time: time.toSettings(ensemble: .all(3)), in: batch))
        try await batch.prepare()
        let expected: [Float] = [5, 5, 10, 10, 10, 10]
        let result = try await plan.get()
        try #require(result.nMembers == 3)
        for i in 0..<result.nMembers {
            let values = try result.series(location: 0, member: i)
            if rank == 3 || i == 1 {
                #expect(values.dropLast() == expected[...])
            } else if i == 0 {
                #expect(values.dropLast().allSatisfy { $0 == 0 })
            } else {
                #expect(values.allSatisfy { $0.isNaN })
            }
            #expect(values.last?.isNaN == true)
        }
    }

    @Test(arguments: [2, 3, 4], [true, false])
    func spatialChunksPreserveLocationMemberAndTimeOrder(rank: Int, changeLayout: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("data/ncep_gfs013/wind_u_component_10m")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dimensions: [UInt64] = rank == 2 ? [16, 4] : rank == 3 ? [2, 4, 4] : [2, 4, 2, 4]
        for file in 0...1 {
            let chunks: [UInt64]
            switch rank {
            case 2: chunks = file == 0 || !changeLayout ? [4, 4] : [8, 4]
            case 3: chunks = file == 0 || !changeLayout ? [2, 2, 4] : [1, 4, 4]
            default: chunks = file == 0 || !changeLayout ? [2, 2, 1, 4] : [1, 4, 2, 4]
            }
            let path = directory.appendingPathComponent("chunk_\(file).om").path
            let writer = OmFileWriter(fn: try FileHandle.createNewFile(file: path), initialCapacity: 1024)
            var data = [Float]()
            for position in 0..<8 {
                for member in 0..<(rank == 3 ? 1 : 2) {
                    for t in 0..<4 { data.append(Float(100 * position + 10 * member + file * 4 + t)) }
                }
            }
            let array = try writer.writeArray(data: data, dimensions: dimensions, chunkDimensions: chunks, compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
            try writer.writeTrailer(rootVariable: try writer.write(array: array, name: "", children: []))
        }
        let local = try OmFileSystemLocal.Directory(path: root.path)
        await local.updateIfRequired()
        let storage = OmFileSystemManager(localFileSystem: local, remoteFileSystem: nil)
        let grid = RegularGrid(nx: 4, ny: 2, latMin: 45, lonMin: -75, dx: 1, dy: 1)
        let domain = RunFixtureDomain(domainRegistry: .ncep_gfs013, grid: grid)
        let time = TimerangeDt(start: Timestamp(2 * 3600), nTime: 4, dtSeconds: 3600)
        let batch = ReadBatch(multipleLocations: true)
        let locations = PreparedLocations()
        for position in [5, 2, 0, 5] {
            let reader = try await GenericReader<RunFixtureDomain, Gfs013Variable>(domain: domain, position: position, options: options(), fileSystem: storage)
            locations.append(reader.getPrepared(variable: .wind_u_component_10m, time: time.toSettings(ensemble: .all(2)), in: batch))
        }
        try await batch.prepare()
        // The narrower flattened layout spans three tiles, the other layouts two.
        let expectedBlocks = rank == 2 ? (changeLayout ? 5 : 6) : 4
        #expect(batch.native.spatial?.blockCount == expectedBlocks)
        let result = try await locations.get()
        #expect(result.nLocations == 4)
        #expect(result.nMembers == 2)
        #expect(result.time == time)
        #expect(result.data.count == 32)
        #expect(try result.series(location: 0, member: 0) == [502, 503, 504, 505])
        #expect(try result.series(location: 1, member: 1) == (rank == 3 ? [202, 203, 204, 205] : [212, 213, 214, 215]))
        #expect(try result.series(location: 2, member: 0) == [2, 3, 4, 5])
        #expect(try result.series(location: 3, member: 1) == (rank == 3 ? [502, 503, 504, 505] : [512, 513, 514, 515]))
    }

    @Test(arguments: [true, false], [31, 64])
    func spatialReadAcrossDistantWindows(sameTime: Bool, budget: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // The first and last positions share a 2x2 tile. The other 98 occupy
        // different tiles. The fixture domain's default layout is one row high.
        for component in ["wind_u_component_10m", "wind_v_component_10m"] {
            let directory = root.appendingPathComponent("data/ncep_gfs013/\(component)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appendingPathComponent("chunk_0.om").path
            let writer = OmFileWriter(fn: try FileHandle.createNewFile(file: path), initialCapacity: 1024)
            let data = (0..<800).map { component == "wind_u_component_10m" ? Float($0) : Float(0) }
            let array = try writer.writeArray(data: data, dimensions: [2, 100, 4], chunkDimensions: [2, 2, 4],
                                              compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
            try writer.writeTrailer(rootVariable: try writer.write(array: array, name: "", children: []))
        }
        let local = try OmFileSystemLocal.Directory(path: root.path)
        await local.updateIfRequired()
        let storage = OmFileSystemManager(localFileSystem: local, remoteFileSystem: nil)
        let domain = RunFixtureDomain(domainRegistry: .ncep_gfs013, grid: RegularGrid(nx: 100, ny: 2, latMin: 45, lonMin: -75, dx: 1, dy: 1))
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data(#"{"wind_speed_unit":"ms"}"#.utf8))
        let day = TimerangeDt(start: Timestamp(0), nTime: 1, dtSeconds: 86400)
        let speed = try #require(ForecastVariable(rawValue: "wind_speed_10m"))
        typealias Request = ForecastapiResult<MultiDomainsReader>
        var locations = [Request.PerLocation]()
        for index in 0..<100 {
            let position = index == 0 ? 0 : index == 99 ? 101 : index + 1
            let raw = try await GenericReader<RunFixtureDomain, Gfs013Variable>(domain: domain, position: position, options: options(), fileSystem: storage)
            let derived = VariableHourlyDeriver(reader: GenericReaderCached(reader: raw), options: try options(), domainRegistry: domain.domainRegistry)
            let hourly = GenericReaderMultiSameType<ForecastVariable>(reader: [derived])
            let time = TimerangeDt(start: Timestamp(index == 99 && !sameTime ? 3600 : 0), nTime: 2, dtSeconds: 3600)
            let model = MultiDomainsReader(
                domain: .gfs013, readers: (hourly, hourly.makeDailyAggregator(), nil, nil),
                output: .init(query), has15minutely: false,
                time: .init(dailyDisplay: day, dailyRead: day, hourlyDisplay: time, hourlyRead: time, minutely15: time),
                timezone: .gmt, currentTime: Timestamp(0), temporalResolution: .hourly, gridPoint: nil
            )
            locations.append(.init(timezone: .gmt, time: .init(range: day.range, utcOffsetSeconds: 0), locationId: index, results: [model]))
        }
        let request = Request(timeformat: .iso8601, results: locations, currentVariables: nil, minutely15Variables: nil,
                              hourlyVariables: [speed], dailyVariables: nil, weeklyVariables: nil, monthlyVariables: nil)
        let stream = try await ForecastStream(request: request, lookAhead: 3, sectionMajor: false, spatialCacheBytes: budget)
        let schedule = try #require(stream.schedule)
        // Each 2x2 rectangle with two timesteps needs 32 bytes per component.
        #expect(schedule.remaining == (budget == 64 ? 0 : 31))
        for index in locations.indices {
            let hits = schedule.hits
            let location = try await stream.location(at: index)
            #expect(location.locationId == index)
            guard case .float(let series) = try await location.results[0].hourly()?.columns[0].variables[0] else {
                Issue.record("Missing wind speed")
                return
            }
            if index == 99 {
                // Both components must reuse the first window only for matching native ranges.
                #expect(schedule.hits - hits == (sameTime && budget == 64 ? 2 : 0))
                #expect(series == (sameTime ? [404, 405] : [405, 406]))
            } else {
                let start = index == 0 ? 0 : Float((index + 1) * 4)
                #expect(series == [start, start + 1])
            }
            stream.release(index)
        }
        #expect(schedule.remaining == budget)
    }

    @Test func preparedSectionsKeepTheirOwnTimeRanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (hourly, local) = try await windReader(root: root, rank: 3, chunks: 0...5)
        let hours = TimerangeDt(start: Timestamp(6 * 3600), nTime: 4, dtSeconds: 3600)
        let day = TimerangeDt(start: Timestamp(0), nTime: 1, dtSeconds: 86400)
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data(#"{"wind_speed_unit":"ms"}"#.utf8))
        let model = MultiDomainsReader(
            domain: .gfs013, readers: (hourly, hourly.makeDailyAggregator(), nil, nil),
            output: .init(query), has15minutely: true,
            time: .init(dailyDisplay: day, dailyRead: day, hourlyDisplay: hours, hourlyRead: hours, minutely15: TimerangeDt(start: Timestamp(9 * 3600), nTime: 2, dtSeconds: 900)),
            timezone: .init(utcOffsetSeconds: 0, identifier: "GMT", abbreviation: "GMT"),
            currentTime: Timestamp(9 * 3600), temporalResolution: .hourly, gridPoint: nil
        )
        let speed = try #require(ForecastVariable(rawValue: "wind_speed_10m"))
        let batch = ReadBatch()
        let output = model.prepare(variables: .init(currentVariables: [speed], minutely15Variables: [speed], hourlyVariables: [speed],
                                dailyVariables: [.wind_speed_10m_mean], weeklyVariables: nil, monthlyVariables: nil), in: batch)
        try await batch.prepare()
        try FileManager.default.removeItem(at: root.appendingPathComponent("data"))
        await local.updateRecursivelyIfRequired(now: Timestamp.now().add(hours: 1))

        #expect(try await output.current()?.columns.first?.value == 10)
        guard case .float(let daily) = try await output.daily()?.columns.first?.variables.first,
              case .float(let quarterHours) = try await output.minutely15()?.columns.first?.variables.first,
              case .float(let values) = try await output.hourly()?.columns.first?.variables.first else {
            Issue.record("Missing prepared wind output")
            return
        }
        #expect(daily == [12.5])
        #expect(quarterHours == [10, 10])
        #expect(values == [5, 5, 10, 10])
    }

    private func windReader(root: URL, rank: Int, chunks: ClosedRange<Int>) async throws -> (VariableHourlyDeriver<GenericReaderCached<RunFixtureDomain, Gfs013Variable>>, OmFileSystemLocal.Directory) {
        let domain = RunFixtureDomain(domainRegistry: .ncep_gfs013)
        let dimensions: [UInt64] = rank == 2 ? [2, 4] : rank == 3 ? [1, 1, 4] : [1, 1, 2, 4]
        let level = rank == 3 ? 0 : 1
        for (name, component) in [("wind_u_component_10m", Float(3)), ("wind_v_component_10m", Float(4))] {
            let directory = root.appendingPathComponent("data/ncep_gfs013/\(name)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for chunk in chunks {
                let path = directory.appendingPathComponent("chunk_\(chunk).om").path
                let writer = OmFileWriter(fn: try FileHandle.createNewFile(file: path), initialCapacity: 1024)
                let data = [Float](repeating: 0, count: level * 4) + [Float](repeating: component * Float(chunk), count: 4)
                let array = try writer.writeArray(data: data, dimensions: dimensions, chunkDimensions: dimensions, compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
                try writer.writeTrailer(rootVariable: try writer.write(array: array, name: "", children: []))
            }
        }
        let local = try OmFileSystemLocal.Directory(path: root.path)
        await local.updateIfRequired()
        let storage = OmFileSystemManager(localFileSystem: local, remoteFileSystem: nil)
        let raw = try await GenericReader<RunFixtureDomain, Gfs013Variable>(domain: domain, position: 0, options: options(), fileSystem: storage)
        return (VariableHourlyDeriver(reader: GenericReaderCached(reader: raw), options: try options(), domainRegistry: domain.domainRegistry), local)
    }

    @Test func ordinaryReaderDoesNotRequireRunMetadata() async throws {
        // Any metadata lookup throws, proving that readers without a run skip it.
        let domain = RunFixtureDomain(availability: .failure)
        let reader = try await GenericReader<RunFixtureDomain, GemVariable>(domain: domain, position: 0, options: options())
        #expect(reader.run == nil)
        #expect(reader.modelLat == 45)
        #expect(reader.modelLon == -75)
    }

    @Test func outsideGridStillReturnsNilWithoutRun() async throws {
        let reader = try await GenericReader<RunFixtureDomain, GemVariable>(domain: .init(availability: .failure), lat: -80, lon: 100, elevation: 0, mode: .nearest, options: options())
        #expect(reader == nil)
    }

    @Test(arguments: [true, false], [true, false])
    func primaryCoverageFlagControlsSecondaryFallback(localCoverage: Bool, requirePrimaryCoverage: Bool) async throws {
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [.domain(RunFixtureDomain(grid: grid(coversLocation: localCoverage)), GemVariable.self)],
            secondary: [.domain(RunFixtureDomain(), GemVariable.self)],
            requirePrimaryCoverage: requirePrimaryCoverage
        )
        let result = try await mapping.getReaders(lat: 45, lon: -75, elevation: .nan, mode: .nearest, options: options())
        #expect((result?.hourly != nil) == (localCoverage || !requirePrimaryCoverage))
        #expect(mapping.gridForBoundingBoxRequests == nil)
    }

    @Test(arguments: [true, false])
    func singleWithPrecipitationProbabilityRequiresPrimaryCoverage(localCoverage: Bool) async throws {
        let mapping = MultiDomains.DomainReaderMapping.singleWithPrecipitationProbability(
            RunFixtureDomain(grid: grid(coversLocation: localCoverage)), GemVariable.self, precipitationProb: RunFixtureDomain()
        )
        let result = try await mapping.getReaders(lat: 45, lon: -75, elevation: .nan, mode: .nearest, options: options())
        if localCoverage {
            #expect(result?.hourly != nil)
        } else {
            #expect(result == nil)
        }
    }

    @Test func queryPassesRunToReaderOptions() throws {
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data(#"{"run":"2026-06-01T06:00"}"#.utf8))
        let options = try query.readerOptions()
        #expect(options.run == query.run)
    }

    @Test(arguments: [true, false])
    func explicitRunAlsoRespectsPrimaryCoverage(requirePrimaryCoverage: Bool) async throws {
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [.domain(RunFixtureDomain(grid: grid(coversLocation: false), availability: .available(run.toTimestamp())), GemVariable.self)],
            secondary: [.domain(RunFixtureDomain(availability: .available(run.toTimestamp())), GemVariable.self)],
            requirePrimaryCoverage: requirePrimaryCoverage
        )
        let result = try await mapping.getReaders(lat: 45, lon: -75, elevation: .nan, mode: .nearest, options: options(run: run))
        #expect((result?.hourly != nil) == !requirePrimaryCoverage)
    }

    @Test func readerRetainsValidatedRun() async throws {
        let domain = RunFixtureDomain(availability: .available(run.toTimestamp()))
        var options = try options(run: run)
        let positioned = try await GenericReader<RunFixtureDomain, GemVariable>(domain: domain, position: 0, options: options)
        let located = try #require(await GenericReader<RunFixtureDomain, GemVariable>(domain: domain, lat: 45, lon: -75, elevation: .nan, mode: .nearest, options: options))
        options.run = nil
        #expect(positioned.run == run)
        #expect(located.run == run)
    }

    @Test(arguments: [true, false], [true, false])
    func eitherGenerationCanSupplyRun(oldAvailable: Bool, newAvailable: Bool) async throws {
        let old = RunFixtureDomain(availability: oldAvailable ? .available(run.toTimestamp()) : .missing)
        let new = RunFixtureDomain(domainRegistry: .cmc_gem_rdps_10km, availability: newAvailable ? .available(run.toTimestamp()) : .missing)
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [.mixedBeforeDerivation(MultiDomains.SameVariableReaderGroup(domains: [old, new], variableType: GemVariable.self, derivationDomain: new))],
            requirePrimaryCoverage: true
        )
        if oldAvailable || newAvailable {
            let result = try await mapping.getReaders(lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options(run: run))
            #expect(result?.hourly != nil)
        } else {
            await #expect {
                _ = try await mapping.getReaders(lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options(run: run))
            } throws: { error in
                guard case ForecastApiError.modelRunUnavailable(let model, let timestamp) = error else { return false }
                return model == new.domainRegistry && timestamp == run.toTimestamp()
            }
        }
    }

    @Test(arguments: [true, false], [true, false])
    func secondaryRunDoesNotDetermineAvailability(primaryAvailable: Bool, secondaryAvailable: Bool) async throws {
        let primary = RunFixtureDomain(availability: primaryAvailable ? .available(run.toTimestamp()) : .missing)
        let secondary = RunFixtureDomain(domainRegistry: .cmc_gem_geps, availability: secondaryAvailable ? .available(run.toTimestamp()) : .missing)
        let mapping = MultiDomains.DomainReaderMapping.singleWithPrecipitationProbability(primary, GemVariable.self, precipitationProb: secondary)
        if primaryAvailable {
            let result = try await mapping.getReaders(lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options(run: run))
            #expect(result?.hourly != nil)
        } else {
            await #expect {
                _ = try await mapping.getReaders(lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options(run: run))
            } throws: { error in
                guard case ForecastApiError.modelRunUnavailable(let model, let timestamp) = error else { return false }
                return model == primary.domainRegistry && timestamp == run.toTimestamp()
            }
        }
    }

    @Test func availableRawGroupOutsideCoverageDoesNotReportMissingRun() async throws {
        let old = RunFixtureDomain(availability: .available(run.toTimestamp()))
        let new = RunFixtureDomain(domainRegistry: .cmc_gem_rdps_10km, availability: .missing)
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [.mixedBeforeDerivation(MultiDomains.SameVariableReaderGroup(domains: [old, new], variableType: GemVariable.self, derivationDomain: new))],
            requirePrimaryCoverage: true
        )
        let result = try await mapping.getReaders(lat: -80, lon: 100, elevation: 0, mode: .nearest, options: options(run: run))
        #expect(result == nil)
    }

    @Test(arguments: [true, false])
    func metadataErrorsAreNotSuppressed(secondaryFails: Bool) async throws {
        let primary = RunFixtureDomain(availability: secondaryFails ? .available(run.toTimestamp()) : .failure)
        let secondary = RunFixtureDomain(domainRegistry: .cmc_gem_geps, availability: secondaryFails ? .failure : .available(run.toTimestamp()))
        let mapping = MultiDomains.DomainReaderMapping.singleWithPrecipitationProbability(primary, GemVariable.self, precipitationProb: secondary)
        await #expect(throws: DecodingError.self) {
            _ = try await mapping.getReaders(lat: 45, lon: -75, elevation: 100, mode: .nearest, options: options(run: run))
        }
    }

    @Test(arguments: [true, false])
    func boundingBoxSkipsMissingPrimaryRuns(newAvailable: Bool) async throws {
        let old = RunFixtureDomain(availability: .missing)
        let new = RunFixtureDomain(domainRegistry: .cmc_gem_rdps_10km, availability: newAvailable ? .available(run.toTimestamp()) : .missing)
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [
                .domain(old, GemVariable.self),
                .mixedBeforeDerivation(MultiDomains.SameVariableReaderGroup(domains: [new], variableType: GemVariable.self, derivationDomain: new))
            ],
            gridForBoundingBoxRequests: old,
            prefetchAllReaders: true, smoothTransitions: false
        )
        if newAvailable {
            let result = try await MultiDomains.cmc_gem_rdps.getReaders(gridpoint: 0, mapping: mapping, options: options(run: run))
            #expect(result.hourly != nil)
        } else {
            await #expect {
                _ = try await MultiDomains.cmc_gem_rdps.getReaders(gridpoint: 0, mapping: mapping, options: options(run: run))
            } throws: { error in
                guard case ForecastApiError.modelRunUnavailable = error else { return false }
                return true
            }
        }
    }

    @Test(arguments: [true, false])
    func boundingBoxPreservesOutputCoordinatesWithMixedSources(mixedSchemas: Bool) async throws {
        let output = RunFixtureDomain(grid: RegularGrid(nx: 3, ny: 1, latMin: 45, lonMin: -75, dx: 0.02, dy: 0.02))
        let native = RunFixtureDomain(
            domainRegistry: .cmc_gem_rdps_10km,
            grid: RegularGrid(nx: 1, ny: 1, latMin: 45.01, lonMin: -74.98, dx: 1, dy: 1)
        )
        let group: any MultiDomains.RawReaderGroupProtocol = mixedSchemas
            ? MultiDomains.SupplementalReaderGroup(primary: (native, GemVariable.self), supplemental: (output, GemVariable.self))
            : MultiDomains.SameVariableReaderGroup(domains: [native], variableType: GemVariable.self, derivationDomain: native)
        let mapping = MultiDomains.DomainReaderMapping(
            primary: [
                .domain(output, GemVariable.self),
                .mixedBeforeDerivation(group)
            ], 
            gridForBoundingBoxRequests: output
        )
        for position in 0..<3 {
            let result = try await MultiDomains.dwd_icon_d2.getReaders(gridpoint: position, mapping: mapping, options: options())
            let hourly = try #require(result.hourly)
            let expected = output.grid.getCoordinates(gridpoint: position)
            let remapped = try await GenericReader<RunFixtureDomain, GemVariable>(
                domain: native, position: 0, modelCoordinates: expected, elevation: 500, options: options()
            )
            #expect(remapped.targetElevation == 500)
            #expect(remapped.modelLat == expected.latitude)
            #expect(remapped.modelLon == expected.longitude)
            let rawGroup = try #require(await group.makeReader(selection: .outputGridCell(latitude: expected.latitude, longitude: expected.longitude), elevation: .nan, options: options()))
            #expect(rawGroup.reader.modelLat == expected.latitude)
            #expect(rawGroup.reader.modelLon == expected.longitude)
            #expect(hourly.modelLat == expected.latitude)
            #expect(hourly.modelLon == expected.longitude)
            #expect(result.daily?.modelLat == expected.latitude)
            #expect(result.daily?.modelLon == expected.longitude)
        }
    }

    private func grid(coversLocation: Bool) -> RegularGrid {
        RegularGrid(nx: 1, ny: 1, latMin: coversLocation ? 45 : 0, lonMin: -75, dx: 1, dy: 1)
    }
}

/// An in-memory domain: run availability is explicit and static files are disabled.
private struct RunFixtureDomain: GenericDomain {
    enum Availability: Sendable {
        case available(Timestamp)
        case missing
        case failure
    }

    var domainRegistry = DomainRegistry.cmc_gem_rdps
    let domainRegistryStatic: DomainRegistry? = nil
    var grid: any Gridable = RegularGrid(nx: 1, ny: 1, latMin: 45, lonMin: -75, dx: 1, dy: 1)
    var availability: Availability = .missing
    let dtSeconds = 3600
    let updateIntervalSeconds = 21600
    let masterTimeRange: Range<Timestamp>? = nil
    let omFileLength = 4
    let countEnsembleMember = 1

    func isRunAvailable(run: Timestamp) async throws -> Bool {
        switch availability {
        case .available(let expectedRun):
            #expect(run == expectedRun)
            return run == expectedRun
        case .missing:
            return false
        case .failure:
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid run metadata"))
        }
    }
}
