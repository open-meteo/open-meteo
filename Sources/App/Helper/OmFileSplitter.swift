import Foundation
@preconcurrency import OmFileFormat
import Vapor
import OmFileIO

/// Read any time from multiple files
struct OmFileSplitter {
    let domain: DomainRegistry

    let masterTimeRange: Range<Timestamp>?

    /// actually also in file
    var nLocations: Int { nx * ny * nMembers }

    let ny: Int
    let nx: Int

    /// Number of ensemble members or levels
    let nMembers: Int

    /// actually also in file
    let nTimePerFile: Int

    /// Decoded chunks shared by the locations of one request. Only used to read single locations
    var decodedChunks: DecodedChunkCache? = nil

    /// Compression ratio largly depends on chunk size for location. For small timeranges e.g. icon-d2 (121 timesteps per file the nlocation parameter effects the file size:
    /// 1 = 2.09 GB
    /// 2 = 1.15 GB
    /// 6 = 870.7 MB
    /// 12 = 739.4 MB
    /// 24 = 683.7 MB
    /// 33 = 669.2 MB
    /// 48 = 650 MB
    /// 96 = 637.1 MB
    /// Decompress performance is mostly the same, because the chunks are so small, that IO overhead is more dominant than CPU cycles
    let chunknLocations: Int

    /// With dynamic nLocation selection based on time, we get chunk locations for each domain. Minimum is set to 6, because spatial correlation does not work well with lower than 6 steps
    /// icon = 12
    /// icon-eu =  16
    /// icon-d2 = 25
    /// ecmwf = 30
    /// NOTE: careful with reducing nchunkLocation, because updates will use the wrong buffer size!!!!
    static func calcChunknLocations(nTimePerFile: Int) -> Int {
        max(6, 3072 / nTimePerFile)
    }

    init<Domain: GenericDomain>(_ domain: Domain, nMembers: Int? = nil, chunknLocations: Int? = nil, decodedChunks: DecodedChunkCache? = nil) {
        self.init(
            domain: domain.domainRegistry,
            nMembers: max(nMembers ?? domain.countEnsembleMember, 1),
            nx: domain.grid.nx,
            ny: domain.grid.ny,
            nTimePerFile: domain.omFileLength,
            masterTimeRange: domain.masterTimeRange,
            chunknLocations: chunknLocations
        )
        self.decodedChunks = decodedChunks
    }

    init(domain: DomainRegistry, nMembers: Int, nx: Int, ny: Int, nTimePerFile: Int, masterTimeRange: Range<Timestamp>?, chunknLocations: Int? = nil) {
        self.domain = domain
        self.nMembers = nMembers
        self.nx = nx
        self.ny = ny
        self.nTimePerFile = nTimePerFile
        self.masterTimeRange = masterTimeRange
        self.chunknLocations = chunknLocations ?? min(nx, Self.calcChunknLocations(nTimePerFile: nTimePerFile))
    }

    /// Spatial blocks read while converting to time-series files. Align temporary
    /// input chunks with these blocks to avoid repeatedly decoding partial chunks.
    var spatialReadChunkDimensions: (y: Int, x: Int) {
        let budget = 2 * 1024 * 1024
        let x = max(1, min(nx, budget / nTimePerFile / nMembers / chunknLocations * chunknLocations))
        let y = max(1, min(ny, budget / nTimePerFile / nMembers / x))
        return (y, x)
    }

    /// File name and series directory of a variable. Resolved once per request if `decodedChunks` is set.
    func resolveSeries<Variable: GenericVariable>(variable: Variable, time: TimerangeDtAndSettings) async throws -> DecodedChunkCache.ResolvedSeries {
        guard let decodedChunks else {
            let file = variable.omFileName.file
            let directory = try await OmFileSystemManager.instance.getSeriesDirectory(domain: domain, variable: file, ensembleMember: time.ensembleMember, previousDay: time.previousDay)
            return .init(file: file, directory: directory)
        }
        let key = DecodedChunkCache.SeriesKey(domain: domain, variable: variable, ensembleMember: time.ensembleMember, previousDay: time.previousDay)
        if let series = decodedChunks.series(key) {
            return series
        }
        let file = variable.omFileName.file
        let directory = try await OmFileSystemManager.instance.getSeriesDirectory(domain: domain, variable: file, ensembleMember: time.ensembleMember, previousDay: time.previousDay)
        return decodedChunks.insert(key, .init(file: file, directory: directory))
    }

    /// Prefetch all required data into memory
    func willNeed<Variable: GenericVariable>(variable: Variable, location: Range<Int>, level: Int, time: TimerangeDtAndSettings, run: IsoDateTime? = nil) async throws {
        if run != nil {
            try await willNeed(variable: variable.omFileName.file, location: location, level: level, time: time, run: run)
            return
        }
        guard let directory = try await resolveSeries(variable: variable, time: time).directory else {
            return
        }
        try await willNeed(directory: directory, location: location, level: level, time: time)
    }

    /// Prefetch all required data into memory
    func willNeed(variable: String, location: Range<Int>, level: Int, time: TimerangeDtAndSettings, run: IsoDateTime? = nil) async throws {
        // TODO: maybe we can keep the file handles better in scope
        /// Read individual runs from dedicated database
        if let run {
            let indexTime = time.time.toIndexTime()
            let nTime = indexTime.count
            let file = OmFileType.run(domain: domain, variable: variable, run: run)
            try await OmFileSystemManager.instance.with(file: file) { omFile in
                guard let timestamps = omFile.timestamps else {
                    return
                }
                let fullRunTime = TimerangeDt(start: timestamps[0], to: timestamps[timestamps.count - 1].add(time.dtSeconds), dtSeconds: time.dtSeconds)
                
                /// Fixed time resolution. Can use linear reads into output array
                if fullRunTime.count == timestamps.count {
                    if let offsets = indexTime.intersect(fileTime: fullRunTime.toIndexTime()) {
                        try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    }
                    return
                }
                /// Prefetch entire run
                try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: timestamps.count, nMembers: nMembers, location: location, level: level, timeOffsets: (file: 0..<timestamps.count, array:  0..<timestamps.count))
            }
            return
        }


        guard let directory = try await OmFileSystemManager.instance.getSeriesDirectory(domain: domain, variable: variable, ensembleMember: time.ensembleMember, previousDay: time.previousDay) else {
            return
        }
        try await willNeed(directory: directory, location: location, level: level, time: time)
    }

    /// Prefetch the files of a series directory
    private func willNeed(directory: OmFileSystemManager.SeriesDirectory, location: Range<Int>, level: Int, time: TimerangeDtAndSettings) async throws {
        let indexTime = time.time.toIndexTime()
        let nTime = indexTime.count
        /// If yearly files are present, the start parameter is moved to read fewer files later
        var start = indexTime.lowerBound

        if let masterTimeRange {
            let fileTime = TimerangeDt(range: masterTimeRange, dtSeconds: time.dtSeconds).toIndexTime()
            if let offsets = indexTime.intersect(fileTime: fileTime) {
                try await directory.withMaster(payloadType: OmFileType.self) { omFile in
                    try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    start = fileTime.upperBound
                }
            }
        }
        if start >= indexTime.upperBound {
            return
        }

        if !directory.yearRange.isEmpty {
            let startYear = time.range.lowerBound.toComponents().year
            /// end year is included in itteration range
            let endYear = time.range.upperBound.add(-1 * time.dtSeconds).toComponents().year
            for year in (startYear..<endYear + 1).clamped(to: directory.yearRange) {
                let yeartime = TimerangeDt(start: Timestamp(year, 1, 1), to: Timestamp(year + 1, 1, 1), dtSeconds: time.dtSeconds)
                /// as index
                let fileTime = yeartime.toIndexTime()
                guard let offsets = indexTime.intersect(fileTime: fileTime) else {
                    continue
                }
                try await directory.withYear(year: year, payloadType: OmFileType.self) { omFile in
                    try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    start = fileTime.upperBound
                }
            }
        }
        if start >= indexTime.upperBound {
            return
        }
        
        // Rolling files for ensemble data
        if nMembers > 1 {
            if try await directory.withRolling(payloadType: OmFileType.self, fn: { omFile -> Bool in
                guard let fileTime = omFile.timeRangeDt else {
                    return true
                }
                guard let offsets = indexTime.intersect(fileTime: fileTime.toIndexTime()) else {
                    return true
                }
                try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                return true
            }) == true {
                return
            }
        }
        
        let subring = start ..< indexTime.upperBound
        for timeChunk in subring.divideRoundedUp(divisor: nTimePerFile).clamped(to: directory.chunkRange) {
            let fileTime = timeChunk * nTimePerFile ..< (timeChunk + 1) * nTimePerFile
            guard let offsets = subring.intersect(fileTime: fileTime) else {
                continue
            }
            try await directory.withChunk(index: timeChunk, payloadType: OmFileType.self) { omFile in
                try await omFile.reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
            }
        }
    }

    func read2D<Variable: GenericVariable>(variable: Variable, location: Range<Int>, level: Int, time: TimerangeDtAndSettings, run: IsoDateTime? = nil) async throws -> Array2DFastTime {
        let data = try await read(variable: variable, location: location, level: level, time: time, run: run)
        return Array2DFastTime(data: data, nLocations: location.count, nTime: time.time.count)
    }

    func read<Variable: GenericVariable>(variable: Variable, location: Range<Int>, level: Int, time: TimerangeDtAndSettings, run: IsoDateTime? = nil) async throws -> [Float] {
        if let data = try await readIfPresent(variable: variable, location: location, level: level, time: time, run: run) {
            return data
        }
        OmMetrics.memoryReadAllocated.wrappingAdd(time.time.count * location.count * MemoryLayout<Float>.stride, ordering: .relaxed)
        return [Float](repeating: .nan, count: time.time.count * location.count)
    }

    /// Like `read`, but returns nil if no file stores this variable for the requested time.
    /// Callers can then skip interpolation and aggregation of data that would only contain NaN.
    func readIfPresent<Variable: GenericVariable>(variable: Variable, location: Range<Int>, level: Int, time: TimerangeDtAndSettings, run: IsoDateTime? = nil) async throws -> [Float]? {
        let indexTime = time.time.toIndexTime()
        let nTime = indexTime.count
        var start = indexTime.lowerBound

        /// Read individual runs from dedicated database
        if let run {
            OmMetrics.memoryReadAllocated.wrappingAdd(nTime * location.count * MemoryLayout<Float>.stride, ordering: .relaxed)
            var out = [Float](repeating: .nan, count: nTime * location.count)
            let file = OmFileType.run(domain: domain, variable: variable.omFileName.file, run: run)
            try await OmFileSystemManager.instance.with(file: file) { omFile in
                guard let timestamps = omFile.timestamps else {
                    return
                }
                // Include hindcast samples and leave room to distribute the first accumulation back toward initialization.
                let fullRunTime = TimerangeDt(start: min(run.toTimestamp(), timestamps[0]), to: timestamps[timestamps.count - 1].add(time.dtSeconds), dtSeconds: time.dtSeconds)
                guard let offsets = indexTime.intersect(fileTime: fullRunTime.toIndexTime()) else {
                    return
                }
                
                /// Fixed time resolution. Can use linear reads into output array
                if fullRunTime.count == timestamps.count {
                    try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    return
                }
                
                /// Run is using irregular time spacing. Read entire run and copy timestamps afterwards
                var runData = [Float](repeating: .nan, count: fullRunTime.count * location.count)
                // nTime is the destination row width per location, including gaps between stored timestamps.
                try await omFile.reader.read3D(into: &runData, ny: ny, nx: nx, nTime: fullRunTime.count, nMembers: nMembers, location: location, level: level, timeOffsets: (file: 0..<timestamps.count, array:  0..<timestamps.count))
                
                /// Correct the timestep placement... E.g. DDDDD--- to DDDD-D-D-D
                for t in timestamps.enumerated().reversed() {
                    guard let pos = fullRunTime.index(of: t.element), pos != t.offset else {
                        continue
                    }
                    for l in 0..<location.count {
                        runData[l * fullRunTime.count + pos] = runData[l * fullRunTime.count + t.offset]
                        runData[l * fullRunTime.count + t.offset] = .nan
                    }
                }
                guard let grid = try await domain.getDomain()?.grid else {
                    fatalError("Did not get domain grid for \(domain)")
                }
                
                /// Interpolate missing time steps
                runData.interpolateInplace(type: variable.interpolation, time: fullRunTime, grid: grid, locationRange: location)
                
                /// Map timestamps into correct position
                for (array, file) in zip(offsets.array, offsets.file) {
                    for l in 0..<location.count {
                        out[l * nTime + array] = runData[l * fullRunTime.count + file]
                    }
                }
            }
            return out
        }

        let series = try await resolveSeries(variable: variable, time: time)
        guard let directory = series.directory else {
            return nil
        }
        /// Without master, yearly or rolling files, only time chunks can contain data
        if masterTimeRange == nil, directory.yearRange.isEmpty, nMembers <= 1, indexTime.divideRoundedUp(divisor: nTimePerFile).clamped(to: directory.chunkRange).isEmpty {
            return nil
        }
        OmMetrics.memoryReadAllocated.wrappingAdd(nTime * location.count * MemoryLayout<Float>.stride, ordering: .relaxed)
        /// If yearly files are present, the start parameter is moved to read fewer files later
        var out = [Float](repeating: .nan, count: nTime * location.count)

        if let masterTimeRange {
            let fileTime = TimerangeDt(range: masterTimeRange, dtSeconds: time.dtSeconds).toIndexTime()
            if let offsets = indexTime.intersect(fileTime: fileTime) {
                try await directory.withMaster(payloadType: OmFileType.self) { omFile in
                    try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    start = fileTime.upperBound
                }
            }
        }

        if !directory.yearRange.isEmpty {
            let startYear = time.range.lowerBound.toComponents().year
            /// end year is included in itteration range
            let endYear = time.range.upperBound.add(-1 * time.dtSeconds).toComponents().year
            for year in (startYear..<endYear + 1).clamped(to: directory.yearRange) {
                let yeartime = TimerangeDt(start: Timestamp(year, 1, 1), to: Timestamp(year + 1, 1, 1), dtSeconds: time.dtSeconds)
                /// as index
                let fileTime = yeartime.toIndexTime()
                guard let offsets = indexTime.intersect(fileTime: fileTime) else {
                    continue
                }
                try await directory.withYear(year: year, payloadType: OmFileType.self) { omFile in
                    try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                    start = fileTime.upperBound
                }
            }
        }
        let delta = start - indexTime.lowerBound
        if start >= indexTime.upperBound {
            return out
        }
        
        // Rolling files for ensemble data
        if nMembers > 1 {
            if try await directory.withRolling(payloadType: OmFileType.self, fn: { omFile in
                guard let fileTime = omFile.timeRangeDt else {
                    return true
                }
                guard let offsets = indexTime.intersect(fileTime: fileTime.toIndexTime()) else {
                    return true
                }
                try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: offsets)
                return true
            }) == true {
                return out
            }
        }
        
        let subring = start ..< indexTime.upperBound
        for timeChunk in subring.divideRoundedUp(divisor: nTimePerFile).clamped(to: directory.chunkRange) {
            let fileTime = timeChunk * nTimePerFile ..< (timeChunk + 1) * nTimePerFile
            guard let offsets = subring.intersect(fileTime: fileTime) else {
                continue
            }
            if let decodedChunks, location.count == 1, nMembers <= 1 {
                try await readChunkSegment(directory: directory, decodedChunks: decodedChunks, variable: series.file, time: time, timeChunk: timeChunk, location: location.lowerBound, level: level, timeOffsets: (offsets.file, offsets.array.add(delta)), into: &out, nTime: nTime)
                continue
            }
            try await directory.withChunk(index: timeChunk, payloadType: OmFileType.self) { omFile in
                try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: (offsets.file, offsets.array.add(delta)))
            }
        }
        return out
    }

    /// Read one location from a time chunk. Decode all cells of the same chunk in this grid row once and keep them in
    /// `decodedChunks`, so neighbouring locations of the same request copy their values instead of decoding again.
    private func readChunkSegment(directory: OmFileSystemManager.SeriesDirectory, decodedChunks: DecodedChunkCache, variable: String, time: TimerangeDtAndSettings, timeChunk: Int, location: Int, level: Int, timeOffsets: (file: Range<Int>, array: Range<Int>), into out: inout [Float], nTime: Int) async throws {
        let x = location % nx
        let segmentStart = location - x % chunknLocations
        let segmentEnd = min(segmentStart + chunknLocations, location - x + nx)
        let nFileTime = timeOffsets.file.count
        let key = DecodedChunkCache.Key(domain: domain, variable: variable, ensembleMember: time.ensembleMember, previousDay: time.previousDay, timeChunk: timeChunk, segmentStart: segmentStart, fileTime: timeOffsets.file)
        var segment = decodedChunks.get(key)
        if segment == nil {
            segment = try await directory.withChunk(index: timeChunk, payloadType: OmFileType.self) { omFile -> [Float] in
                guard omFile.reader.getDimensionsCount() == 3 else {
                    // Legacy files store levels in the location dimension. Read them directly.
                    try await omFile.reader.read3D(into: &out, ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location ..< location + 1, level: level, timeOffsets: timeOffsets)
                    return []
                }
                var data = [Float](repeating: .nan, count: (segmentEnd - segmentStart) * nFileTime)
                try await omFile.reader.read3D(into: &data, ny: ny, nx: nx, nTime: nFileTime, nMembers: nMembers, location: segmentStart ..< segmentEnd, level: level, timeOffsets: (timeOffsets.file, 0 ..< nFileTime))
                decodedChunks.insert(key, data)
                return data
            }
        }
        guard let segment, !segment.isEmpty else {
            return
        }
        let source = (location - segmentStart) * nFileTime
        for i in 0 ..< nFileTime {
            out[timeOffsets.array.lowerBound + i] = segment[source + i]
        }
    }

    /**
     Write new data to the archived storage and combine it with existint data.
     Updates are done in chunks to keep memory size low. Otherwise ICON update would take 4+ GB memory for just this function.
     
     TODO: should use Array3DFastTime
     */
    func updateFromTimeOriented(variable: String, array2d: Array2DFastTime, run: Timestamp, time: TimerangeDt, scalefactor: Float, compression: OmCompressionType = .pfor_delta2d_int16) async throws {
        precondition(array2d.nTime == time.count)
        precondition(array2d.nLocations == nx * ny)

        // Process at most 8 MB at once
        let values = array2d.data
        let nTime = array2d.nTime
        try await updateFromTimeOrientedStreaming3D(variable: variable, run: run, time: time, scalefactor: scalefactor, compression: compression, onlyGeneratePreviousDays: false) { yRange, xRange, _ in
            guard yRange.count == 1 || xRange.count == nx else {
                fatalError("chunk dimensions need to be either parts of X or a mutliple or X")
            }
            let start = Int(yRange.lowerBound) * nx + Int(xRange.lowerBound)
            let count = Int(yRange.count * xRange.count)
            let locationRange = start ..< start + count
            let dataRange = locationRange.multiply(nTime)
            return values[dataRange]
        }
    }

    private struct WriterPerStep {
        let read: OmFileReader<MmapFile>?
        let writeFile: OmFileWriter<FileHandle>
        let write: OmFileWriterArray<Float, FileHandle>
        let writeFn: FileHandle
        let offsets: (file: CountableRange<Int>, array: CountableRange<Int>)
        let file: OmFileType
        let fileName: String
        let skip: Int
    }

    /// Prepare bounded spatial blocks concurrently, then write them in spatial order.
    /// `supplyChunk` runs in workers; statistics and destination files are written serially.
    func updateFromTimeOrientedStreaming3D(variable: String, run: Timestamp, time: TimerangeDt, scalefactor: Float, compression: OmCompressionType = .pfor_delta2d_int16, onlyGeneratePreviousDays: Bool, multipartUploadQueues: [S3MultiFileUploadQueue] = [], concurrent: Int = 1, statisticsWriter: OmEnsembleStatisticsWriter? = nil, supplyChunk: @Sendable @escaping (_ y: Range<UInt64>, _ x: Range<UInt64>, _ member: Range<UInt64>) async throws -> ArraySlice<Float>) async throws {
        
        if nMembers > 1, let retainDays = domain.useRollingDays {
            // Single-member fields such as precipitation probability use normal time chunks,
            // even when their main ensemble domain uses rolling files.
            return try await updateRollingTimeSeries(variable: variable, run: run, time: time, retainDays: retainDays, scalefactor: scalefactor, compression: compression, multipartUploadQueues: multipartUploadQueues, concurrent: concurrent, statisticsWriter: statisticsWriter, supplyChunk: supplyChunk)
        }
        
        let indexTime = time.toIndexTime()
        let indextimeChunked = indexTime.divideRoundedUp(divisor: nTimePerFile)

        /// Previous days of forecast to keep. Max 7 past days
        /// `0..<1` if previous days are not generated
        /// `1..<n` for all previous days
        let previousDaysRange: Range<Int> = onlyGeneratePreviousDays ? (1..<max(1, min(8, time.range.count / 86400))) : (0..<1)
        if previousDaysRange.isEmpty {
            return
        }

        // open all files for all timeranges and write a header
        let writers: [WriterPerStep] = try await indextimeChunked.asyncFlatMap { timeChunk -> [WriterPerStep] in
            let fileTime = timeChunk * nTimePerFile ..< (timeChunk + 1) * nTimePerFile
            guard let offsets = indexTime.intersect(fileTime: fileTime) else {
                return []
            }

            return try await previousDaysRange.asyncMap { previousDay -> WriterPerStep in
                let skip = previousDay * 86400 / time.dtSeconds
                let readFile = OmFileType.domainChunk(domain: domain, variable: variable, type: .chunk, chunk: timeChunk, ensembleMember: 0, previousDay: previousDay)
                try readFile.createDirectory()
                let fileName = readFile.getFilePath()
                //let tempFile = readFile.getFilePath() + "~"
                // Another process might be updating this file right now. E.g. Second flush of GFS ensemble
                //FileManager.default.waitIfFileWasRecentlyModified(at: tempFile)
                //try FileManager.default.removeItemIfExists(at: tempFile)
                let omRead = try? await OmFileReader(mmapFile: fileName)
                let fn = try FileHandle.createNewFile(file: fileName, overwrite: true, temporary: true)
                
                let writeFile = OmFileWriter(fn: fn, initialCapacity: 1024 * 1024)
                let writer = try writeFile.prepareArray(
                    type: Float.self,
                    dimensions: nMembers <= 1 ? [UInt64(ny), UInt64(nx), UInt64(nTimePerFile)] : [UInt64(ny), UInt64(nx), UInt64(nMembers), UInt64(nTimePerFile)],
                    chunkDimensions: nMembers <= 1 ? [1, UInt64(chunknLocations), UInt64(nTimePerFile)] : [1, UInt64(chunknLocations), 1, UInt64(nTimePerFile)],
                    compression: compression,
                    scale_factor: scalefactor,
                    add_offset: 0
                )
                return WriterPerStep(read: omRead, writeFile: writeFile, write: writer, writeFn: fn, offsets: offsets, file: readFile, fileName: fileName, skip: skip)
            }
        }

        let nIndexTime = indexTime.count

        let (processChunkY, processChunkX) = spatialReadChunkDimensions
        // print("Chunks [\(processChunkY),\(processChunkX)] nTimePerFile=\(nTimePerFile) chunknLocations=\(chunknLocations)")
        
        let readers = writers.map { (read: $0.read, offsets: $0.offsets, skip: $0.skip) }
        let blocks = (0..<UInt64(ny)).chunks(ofCount: processChunkY).flatMap { y in
            (0..<UInt64(nx)).chunks(ofCount: processChunkX).map { x in (y: y, x: x) }
        }
        let calculateMeanAndSpread = statisticsWriter?.calculateMeanAndSpread ?? false
        let calculateProbability = statisticsWriter?.calculateProbability ?? false
        let prepared = blocks.mapStream(nConcurrent: concurrent, body: { block in
            let (yRange, xRange) = block
            let memberRange = 0..<UInt64(nMembers)
            let data = try await supplyChunk(yRange, xRange, memberRange)
            let statistics = calculateMeanAndSpread || calculateProbability
                ? OmEnsembleStatisticsWriter.calculate(
                    data: Array3DFastTime(data: Array(data), nLocations: yRange.count * xRange.count, nLevel: memberRange.count, nTime: time.count),
                    meanAndSpread: calculateMeanAndSpread,
                    probability: calculateProbability,
                    dtSeconds: time.dtSeconds
                ) : []
            var merged = [[Float]]()
            for reader in readers {
                var fileData = [Float](repeating: .nan, count: yRange.count * xRange.count * nTimePerFile * nMembers)
                if let omRead = reader.read?.asArray(of: Float.self) {
                    // Read existing data for a range of locations
                    let nDimensions = omRead.getDimensionsCount()
                    switch nDimensions {
                    case 2: // Old legacy file
                        let dimensions: InlineArray<2, UInt64> = omRead.getDimensionsInline()
                        if dimensions[0] == UInt64(ny * nx) {
                            // Dimensions are ok, read data. Ignores legacy ensemble files
                            let start = yRange.lowerBound * UInt64(nx) + xRange.lowerBound
                            let count = UInt64(yRange.count * xRange.count)
                            try await omRead.read(
                                into: &fileData,
                                range: [start ..< start + count, 0..<UInt64(nTimePerFile)]
                            )
                        }
                    case 3:
                        //let dimensions: InlineArray<3, UInt64> = omRead.getDimensionsInline()
                        try await omRead.read(
                            into: &fileData,
                            range: [yRange, xRange, 0..<UInt64(nTimePerFile)]
                        )
                    case 4: // ensemble files
                        //let dimensions: InlineArray<4, UInt64> = omRead.getDimensionsInline()
                        try await omRead.read(
                            into: &fileData,
                            range: [yRange, xRange, memberRange, 0..<UInt64(nTimePerFile)]
                        )
                    default:
                        fatalError("Unexpected number of dimensions (\(nDimensions))")
                    }
                }
                // write "new" data into existing data
                for l in 0 ..< (yRange.count * xRange.count * nMembers) {
                    for (tFile, tArray) in zip(reader.offsets.file, reader.offsets.array) {
                        if tArray < reader.skip {
                            continue
                        }
                        if data[data.startIndex + l * nIndexTime + tArray].isNaN {
                            continue
                        }
                        fileData[nTimePerFile * l + tFile] = data[data.startIndex + l * nIndexTime + tArray]
                    }
                }

                merged.append(fileData)
            }
            return (y: yRange, x: xRange, data: merged, statistics: statistics)
        })
        for try await block in prepared {
            try statisticsWriter?.write(arrays: block.statistics, yCount: block.y.count, xCount: block.x.count)
            let dimensions = nMembers <= 1 ?
                [UInt64(block.y.count), UInt64(block.x.count), UInt64(nTimePerFile)] :
                [UInt64(block.y.count), UInt64(block.x.count), UInt64(nMembers), UInt64(nTimePerFile)]
            for (writer, data) in zip(writers, block.data) {
                try await writer.write.writeDataConcurrent(array: data, arrayDimensions: dimensions, nConcurrent: concurrent)
            }
        }

        /// Write end of file and move it in position
        for writer in writers {
            let previousLastValidTime: Int? = try await writer.read?.getChild(name: "forecast_last_valid_time")?.readScalar()
            let runLastValidTime = time.range.upperBound.add(-time.dtSeconds).timeIntervalSince1970
            let lastValidTime = previousLastValidTime.map { max($0, runLastValidTime) } ?? runLastValidTime
            let finalised = try writer.write.finalise()
            let root = try writer.writeFile.write(array: finalised, name: "", children: [
                try writer.writeFile.write(value: run.timeIntervalSince1970, name: "forecast_reference_time", children: []),
                try writer.writeFile.write(value: lastValidTime, name: "forecast_last_valid_time", children: [])
            ])
            try writer.writeFile.writeTrailer(rootVariable: root)
            // Overwrite existing file, with newly created
            try writer.writeFn.linkTemporary(file: writer.fileName)
            // Keep this exact file open until queued uploads finish reading it.
            for uploadQueue in multipartUploadQueues where uploadQueue.shouldUploadTimeSeriesFile(writer.file) {
                await uploadQueue.uploadMultipart(
                    data: writer.writeFn,
                    objectName: "data/\(writer.file.getRelativeFilePath())",
                    lastModified: .now()
                )
            }
        }
    }
    
    
    /**
     Write time-series data into a single rolling file. Keep last X days from previous runs. Used for ensemble runs, that do not keep historical data.
     
     Write new data to archived storage and combine it with existing data.
     `supplyChunk` should provide data for a couple of thousands locations at once. Updates are done as a stream to lower memory usage
     */
    func updateRollingTimeSeries(variable: String, run: Timestamp, time: TimerangeDt, retainDays: Int, scalefactor: Float, compression: OmCompressionType = .pfor_delta2d_int16, multipartUploadQueues: [S3MultiFileUploadQueue] = [], concurrent: Int = 1, statisticsWriter: OmEnsembleStatisticsWriter? = nil, supplyChunk: @Sendable @escaping (_ y: Range<UInt64>, _ x: Range<UInt64>, _ member: Range<UInt64>) async throws -> ArraySlice<Float>) async throws {
        
        let readFile = OmFileType.domainChunk(domain: domain, variable: variable, type: .rolling, chunk: nil, ensembleMember: 0, previousDay: 0)
        try readFile.createDirectory()
        
        // May not exist on first download
        let omRead = try? await OmFileReader(mmapFile: readFile.getFilePath())
        let readTime = try await omRead?.getTimeRangeDt()
        
        /// Total timerange expanded by `retainDays`
        /// `start`takes the run with hour 0 and subtracts retainDays. This is important to retain the correct time for GFS late runs.
        /// `to` considers the existing readTime upper limit, because side-runs might be shorter than previous runs
        let fileTime = TimerangeDt(
            start: run.with(hour: 0).subtract(days: retainDays),
            to: max(time.range.upperBound, readTime?.range.upperBound ?? time.range.upperBound),
            dtSeconds: time.dtSeconds
        )
        
        let readOffsets = readTime.map { readTime in
            guard readTime.dtSeconds == fileTime.dtSeconds else {
                fatalError("invalid readDtSeconds: \(readTime.dtSeconds), expected: \(fileTime.dtSeconds)")
            }
            return fileTime.toIndexTime().intersect(fileTime: readTime.toIndexTime())
        } ?? nil
        
        // Prepare write
        try readFile.createDirectory()
        let fileName = readFile.getFilePath()
        let writeFn = try FileHandle.createNewFile(file: fileName, overwrite: true, temporary: true)
        let writeFile = OmFileWriter(fn: writeFn, initialCapacity: 1024 * 1024)
        let writer = try writeFile.prepareArray(
            type: Float.self,
            dimensions: nMembers <= 1 ? [UInt64(ny), UInt64(nx), UInt64(fileTime.count)] : [UInt64(ny), UInt64(nx), UInt64(nMembers), UInt64(fileTime.count)],
            chunkDimensions: nMembers <= 1 ? [1, UInt64(chunknLocations), UInt64(fileTime.count)] : [1, UInt64(chunknLocations), 1, UInt64(fileTime.count)],
            compression: compression,
            scale_factor: scalefactor,
            add_offset: 0
        )
        
        guard let writeOffsets = time.toIndexTime().intersect(fileTime: fileTime.toIndexTime()) else {
            fatalError("invalid file time")
        }

        let (processChunkY, processChunkX) = spatialReadChunkDimensions
        // print("Chunks [\(processChunkY),\(processChunkX)] nTimePerFile=\(nTimePerFile) chunknLocations=\(chunknLocations)")
        
        let blocks = (0..<UInt64(ny)).chunks(ofCount: processChunkY).flatMap { y in
            (0..<UInt64(nx)).chunks(ofCount: processChunkX).map { x in (y: y, x: x) }
        }
        let calculateMeanAndSpread = statisticsWriter?.calculateMeanAndSpread ?? false
        let calculateProbability = statisticsWriter?.calculateProbability ?? false
        let prepared = blocks.mapStream(nConcurrent: concurrent, body: { block in
            let (yRange, xRange) = block
            let memberRange = 0..<UInt64(nMembers)
            let data = try await supplyChunk(yRange, xRange, memberRange)
            let statistics = calculateMeanAndSpread || calculateProbability
                ? OmEnsembleStatisticsWriter.calculate(
                    data: Array3DFastTime(data: Array(data), nLocations: yRange.count * xRange.count, nLevel: memberRange.count, nTime: time.count),
                    meanAndSpread: calculateMeanAndSpread,
                    probability: calculateProbability,
                    dtSeconds: time.dtSeconds
                ) : []
            // Each worker owns its history/merge buffer, including the NaN regions
            // outside the old file's time range.
            var fileData = [Float](repeating: .nan, count: yRange.count * xRange.count * fileTime.count * nMembers)
            if let omRead = omRead?.asArray(of: Float.self), let readOffsets {
                // Read existing data for a range of locations
                let nDimensions = omRead.getDimensionsCount()
                switch nDimensions {
                case 3:
                    //let dimensions: InlineArray<3, UInt64> = omRead.getDimensionsInline()
                    try await omRead.read(
                        into: &fileData,
                        range: [yRange, xRange, UInt64(readOffsets.file.lowerBound) ..< UInt64(readOffsets.file.upperBound)],
                        intoCubeOffset: [0, 0, UInt64(readOffsets.array.lowerBound)],
                        intoCubeDimension: [UInt64(yRange.count), UInt64(xRange.count), UInt64(fileTime.count)]

                    )
                case 4: // ensemble files
                    //let dimensions: InlineArray<4, UInt64> = omRead.getDimensionsInline()
                    try await omRead.read(
                        into: &fileData,
                        range: [yRange, xRange, memberRange, UInt64(readOffsets.file.lowerBound) ..< UInt64(readOffsets.file.upperBound)],
                        intoCubeOffset: [0, 0, 0, UInt64(readOffsets.array.lowerBound)],
                        intoCubeDimension: [UInt64(yRange.count), UInt64(xRange.count), UInt64(nMembers), UInt64(fileTime.count)]
                    )
                default:
                    fatalError("Unexpected number of dimensions (\(nDimensions))")
                }
            }
            // write "new" data into existing data
            for l in 0 ..< (yRange.count * xRange.count * nMembers) {
                for (tFile, tArray) in zip(writeOffsets.file, writeOffsets.array) {
                    if data[data.startIndex + l * time.count + tArray].isNaN {
                        continue
                    }
                    fileData[fileTime.count * l + tFile] = data[data.startIndex + l * time.count + tArray]
                }
            }

            return (y: yRange, x: xRange, data: fileData, statistics: statistics)
        })
        for try await block in prepared {
            try statisticsWriter?.write(arrays: block.statistics, yCount: block.y.count, xCount: block.x.count)
            try await writer.writeDataConcurrent(
                array: block.data,
                arrayDimensions: nMembers <= 1 ?
                    [UInt64(block.y.count), UInt64(block.x.count), UInt64(fileTime.count)] :
                    [UInt64(block.y.count), UInt64(block.x.count), UInt64(nMembers), UInt64(fileTime.count)],
                nConcurrent: concurrent
            )
        }

        // Write end of file and move it in position
        let finalised = try writer.finalise()
        let root = try writeFile.write(array: finalised, name: "", children: [
            try writeFile.write(value: run.timeIntervalSince1970, name: "forecast_reference_time", children: []),
            try writeFile.write(value: fileTime.range.lowerBound.timeIntervalSince1970, name: "time_start", children: []),
            try writeFile.write(value: fileTime.range.upperBound.timeIntervalSince1970, name: "time_end", children: []),
            try writeFile.write(value: fileTime.dtSeconds, name: "dt_seconds", children: [])
        ])
        try writeFile.writeTrailer(rootVariable: root)
        try writeFn.linkTemporary(file: fileName)
        // Keep the completed file open while queued uploads read it.
        for uploadQueue in multipartUploadQueues where uploadQueue.shouldUploadTimeSeriesFile(readFile) {
            await uploadQueue.uploadMultipart(
                data: writeFn,
                objectName: "data/\(readFile.getRelativeFilePath())",
                lastModified: .now(),
                commitImmediately: true
            )
        }
    }
}

extension OmFileReader {
    /// Read time axis user in rolling OM files for ensemble data
    func getTimeRangeDt() async throws -> TimerangeDt? {
        let readStart: Int? = try await getChild(name: "time_start")?.readScalar()
        let readEnd: Int? = try await getChild(name: "time_end")?.readScalar()
        let readDtSeconds: Int? = try await getChild(name: "dt_seconds")?.readScalar()
        
        guard let readStart, let readEnd, let readDtSeconds else {
            return nil
        }
        return TimerangeDt(start: Timestamp(readStart), to: Timestamp(readEnd), dtSeconds: readDtSeconds)
    }
}

extension OmFileSplitter {
    /// Prepare a write to store individual time-steps as spatial encoded files
    /// This makes it easier to migrate to the new file format writer
    /// If `nTime` is set, the spatial file contains TIME SERIES oriented steps as well
    static func makeSpatialWriter(domain: GenericDomain, nMembers: Int = 1, nTime: Int = 1) -> OmFileWriterHelper {
        let y = min(domain.grid.ny, 32)
        let x = min(domain.grid.nx, 1024 / y)
        
        if nTime > 1 {
            return OmFileWriterHelper(dimensions: [domain.grid.ny, domain.grid.nx, nTime], chunks: [y, x, nTime])
        }
        return OmFileWriterHelper(dimensions: [domain.grid.ny, domain.grid.nx], chunks: [y, x])
    }
}

extension Range where Bound == Int {
    func toUInt64() -> Range<UInt64> {
        .init(uncheckedBounds: (UInt64(lowerBound), UInt64(upperBound)))
    }
}







extension OmFileReaderArrayProtocol where OmType == Float {
    /// Read data from file. Switch between old legacy files and new multi dimensional files.
    /// Note: `nTime` is the output array nTime. It is not the file nTime!
    /// TODO: nMembers variable is wrong if called via API controller. Aways 1
    func read3D(into: inout [Float], ny: Int, nx: Int, nTime: Int, nMembers: Int, location: Range<Int>, level: Int, timeOffsets: (file: CountableRange<Int>, array: CountableRange<Int>)) async throws {
        switch self.getDimensionsCount() {
        case 2:
            let dimensions: InlineArray<2, UInt64> = getDimensionsInline()
            // Legacy files use 2 dimensions and flatten XY coordinates
            let dim0 = Int(dimensions[0])
            // let dim1 = Int(dimensions[1])
            guard dim0 % (nx * ny) == 0 else {
                return // in case dimensions got change and do not agree anymore, ignore this file
            }
            /// Even worse, they also flatten `levels` dimensions which is used for ensemble files
            let nLevels = dim0 / (nx * ny)
            if nLevels > 1 && location.count > 1 {
                fatalError("Multi level and multi location not supported")
            }
            guard level < nLevels else {
                return
            }
            let nLocations = UInt64(location.count)
            let dim0Range = location.lowerBound * nLevels + level ..< location.lowerBound * nLevels + level + location.count
            try await read(
                into: &into,
                range: [dim0Range.toUInt64(), timeOffsets.file.toUInt64()],
                intoCubeOffset: [0, UInt64(timeOffsets.array.lowerBound)],
                intoCubeDimension: [nLocations, UInt64(nTime)]
            )
        case 3:
            let dimensions: InlineArray<3, UInt64> = getDimensionsInline()
            // File uses dimensions [ny,nx,ntime]
            guard ny == dimensions[0], nx == dimensions[1] else {
                return
            }
            let x = UInt64(location.lowerBound % nx) ..< UInt64((location.upperBound - 1) % nx) + 1
            let y = UInt64(location.lowerBound / nx) ..< UInt64(location.lowerBound / nx + 1)
            let fileTime = UInt64(timeOffsets.file.lowerBound) ..< UInt64(timeOffsets.file.upperBound)
            let range: InlineArray<3, Range<UInt64>> = [y, x, fileTime]
            do {
                try await read(
                    into: &into,
                    range: range,
                    intoCubeOffset: [0, 0, UInt64(timeOffsets.array.lowerBound)],
                    intoCubeDimension: [UInt64(y.count), UInt64(x.count), UInt64(nTime)]
                )
            } catch OmFileFormatSwiftError.omDecoder(let error) {
                print("\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
                throw OmFileFormatSwiftError.omDecoder(error: "\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
            }
        case 4:
            let dimensions: InlineArray<4, UInt64> = getDimensionsInline()
            // File uses dimensions [ny,nx,nLevel,ntime]
            // print("4D \(dimensions.map{Int($0)}) ny\(ny) nx\(nx) nMembers\(nMembers) l\(level)")
            guard ny == dimensions[0], nx == dimensions[1], level < dimensions[2] else {
                return
            }
            let x = UInt64(location.lowerBound % nx) ..< UInt64((location.upperBound - 1) % nx) + 1
            let y = UInt64(location.lowerBound / nx) ..< UInt64(location.lowerBound / nx + 1)
            let l = UInt64(level) ..< UInt64(level + 1)
            let fileTime = UInt64(timeOffsets.file.lowerBound) ..< UInt64(timeOffsets.file.upperBound)
            let range: InlineArray<4, Range<UInt64>> = [y, x, l, fileTime]
            do {
                try await read(
                    into: &into,
                    range: range,
                    intoCubeOffset: [0, 0, 0, UInt64(timeOffsets.array.lowerBound)],
                    intoCubeDimension: [UInt64(y.count), UInt64(x.count), 1, UInt64(nTime)]
                )
            } catch OmFileFormatSwiftError.omDecoder(let error) {
                print("\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
                throw OmFileFormatSwiftError.omDecoder(error: "\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
            }
        default:
            fatalError("ndims not implemented")
        }
    }

    /// Prefetch data for fast access. Switch between old legacy files and new multi dimensional files
    /// Note: `nTime` is the output array nTime. It is not the file nTime!
    /// /// TODO: nMembers variable is wrong if called via API controller. Aways 1
    func willNeed3D(ny: Int, nx: Int, nTime: Int, nMembers: Int, location: Range<Int>, level: Int, timeOffsets: (file: CountableRange<Int>, array: CountableRange<Int>)) async throws {
        switch self.getDimensionsCount() {
        case 2:
            let dimensions: InlineArray<2, UInt64> = getDimensionsInline()
            // Legacy files use 2 dimensions and flatten XY coordinates
            let dim0 = Int(dimensions[0])
            // let dim1 = Int(dimensions[1])
            guard dim0 % (nx * ny) == 0 else {
                return // in case dimensions got change and do not agree anymore, ignore this file
            }
            /// Even worse, they also flatten `levels` dimensions which is used for ensemble files
            let nLevels = dim0 / (nx * ny)
            if nLevels > 1 && location.count > 1 {
                fatalError("Multi level and multi location not supported")
            }
            guard level < nLevels else {
                return
            }
            let dim0Range = location.lowerBound * nLevels + level ..< location.lowerBound * nLevels + level + location.count
            try await willNeed(range: [dim0Range.toUInt64(), timeOffsets.file.toUInt64()])
        case 3:
            let dimensions: InlineArray<3, UInt64> = getDimensionsInline()
            // File uses dimensions [ny,nx,ntime]
            guard ny == dimensions[0], nx == dimensions[1] else {
                return
            }
            let x = UInt64(location.lowerBound % nx) ..< UInt64((location.upperBound - 1) % nx) + 1
            let y = UInt64(location.lowerBound / nx) ..< UInt64(location.lowerBound / nx + 1)
            let fileTime = UInt64(timeOffsets.file.lowerBound) ..< UInt64(timeOffsets.file.upperBound)
            let range: InlineArray<3, Range<UInt64>> = [y, x, fileTime]
            do {
                try await willNeed(range: range)
            } catch OmFileFormatSwiftError.omDecoder(let error) {
                print("\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
                throw OmFileFormatSwiftError.omDecoder(error: "\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
            }
        case 4:
            let dimensions: InlineArray<4, UInt64> = getDimensionsInline()
            // File uses dimensions [ny,nx,nLevel,ntime]
            guard ny == dimensions[0], nx == dimensions[1], level < dimensions[2] else {
                return
            }
            let x = UInt64(location.lowerBound % nx) ..< UInt64((location.upperBound - 1) % nx) + 1
            let y = UInt64(location.lowerBound / nx) ..< UInt64(location.lowerBound / nx + 1)
            let l = UInt64(level) ..< UInt64(level + 1)
            let fileTime = UInt64(timeOffsets.file.lowerBound) ..< UInt64(timeOffsets.file.upperBound)
            let range: InlineArray<4, Range<UInt64>> = [y, x, l, fileTime]
            do {
                try await willNeed(range: range)
            } catch OmFileFormatSwiftError.omDecoder(let error) {
                print("\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
                throw OmFileFormatSwiftError.omDecoder(error: "\(error) range=\(range) [ny=\(ny) nx=\(nx) nTime=\(nTime) location=\(location) nMembers=\(nMembers) level=\(level) timeOffsets=\(timeOffsets)]")
            }
        default:
            fatalError("ndims not implemented")
        }
    }
}
