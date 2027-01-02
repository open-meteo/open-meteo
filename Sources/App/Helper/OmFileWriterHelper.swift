import Foundation
import OmFileFormat
import SwiftNetCDF
import Vapor
import OmFileIO

/// Small helper class to generate compressed files
public final class OmFileWriterHelper: Sendable {
    public let dimensions: [Int]
    public let chunks: [Int]

    public init(dimensions: [Int], chunks: [Int]) {
        self.dimensions = dimensions
        self.chunks = chunks
    }

    /// Write all data at once without any streaming
    /// If `overwrite` is set, overwrite existing files atomically
    @discardableResult
    public func write(file: String, compressionType: OmCompressionType, scalefactor: Float, all: [Float], overwrite: Bool = false) throws -> FileHandle {
        if !overwrite && FileManager.default.fileExists(atPath: file) {
            throw OmFileFormatSwiftError.fileExistsAlready(filename: file)
        }
        let fn = try FileHandle.createNewFile(file: file, overwrite: true, temporary: true)
        try all.writeOmFile(fn: fn, dimensions: dimensions, chunks: chunks, compression: compressionType, scalefactor: scalefactor)
        try fn.linkTemporary(file: file)
        return fn
    }
    
    /*func write(domain: GenericDomain, run: Timestamp, time: Timestamp, member: Int, variable: GenericVariable, data: [Float], storeOnDisk: Bool, compressionType: CompressionType = .pfor_delta2d_int16, overwrite: Bool = false) throws -> GenericVariableHandle {
        let fn: FileHandle
        if storeOnDisk {
            let path = "\(domain.domainRegistry.directorySpatial)\(run.format_directoriesYYYYMMddhhmm)/\(time.iso8601_YYYYMMddTHHmm)/"
            let file = "\(path)\(variable.omFileName.file).om"
            if !overwrite && FileManager.default.fileExists(atPath: file) {
                throw OmFileFormatSwiftError.fileExistsAlready(filename: file)
            }
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let fileTemp = "\(file)~"
            try FileManager.default.removeItemIfExists(at: fileTemp)
            fn = try FileHandle.createNewFile(file: fileTemp)
            try data.writeOmFile(fn: fn, dimensions: dimensions, chunks: chunks, compression: compressionType, scalefactor: variable.scalefactor)
            try FileManager.default.moveFileOverwrite(from: fileTemp, to: file)
        } else {
            let file = "\(OpenMeteo.tempDirectory)/\(Int.random(in: 0..<Int.max)).om"
            try FileManager.default.removeItemIfExists(at: file)
            fn = try FileHandle.createNewFile(file: file)
            try FileManager.default.removeItem(atPath: file)
            try data.writeOmFile(fn: fn, dimensions: dimensions, chunks: chunks, compression: compressionType, scalefactor: variable.scalefactor)
        }
        return GenericVariableHandle(variable: variable, time: time, member: member, fn: fn)
    }*/

    /// The caller validates unique, in-range columns and sorts native samples by time.
    private static func transpose(samples: [(time: Int, data: [Float])], locations: Range<Int>, nTime: Int, native: Bool) -> Array2DFastTime {
        let values = [Float](unsafeUninitializedCapacity: locations.count * nTime) { output, initialized in
            // Dense rows overwrite every element. Only interpolation gaps need NaNs.
            if samples.count != nTime {
                output.initialize(repeating: .nan)
            }
            // Four adjacent stores per row reduce strided writes. A tile of 512 locations
            // keeps the four input slices at 8 KiB while amortizing grid switches.
            let grouped = native ? samples.count / 4 * 4 : 0
            for start in stride(from: 0, to: locations.count, by: 512) {
                let end = min(start + 512, locations.count)
                for i in stride(from: 0, to: grouped, by: 4) {
                    let a = samples[i].data
                    let b = samples[i + 1].data
                    let c = samples[i + 2].data
                    let d = samples[i + 3].data
                    for location in start..<end {
                        let source = locations.lowerBound + location
                        let target = location * nTime + i
                        output[target] = a[source]
                        output[target + 1] = b[source]
                        output[target + 2] = c[source]
                        output[target + 3] = d[source]
                    }
                }
                // Interpolated grids can arrive out of order and have gaps between columns.
                for i in grouped..<samples.count {
                    let column = native ? i : samples[i].time
                    samples[i].data.withUnsafeBufferPointer { input in
                        for location in start..<end {
                            output[location * nTime + column] = input[locations.lowerBound + location]
                        }
                    }
                }
            }
            initialized = output.count
        }
        return Array2DFastTime(data: values, nLocations: locations.count, nTime: nTime)
    }

    /// Transpose bounded row blocks in parallel, then append them
    /// in chunk order. Only the original timesteps and a few row blocks stay in memory.
    /// A nil interpolation keeps only the sorted native samples for rolling files.
    /// Transpose/interpolation timings sum worker time; write measures compression and IO.
    func writeTemporaryTimeSeries(compressionType: OmCompressionType, scalefactor: Float, timesteps: [(time: Int, data: [Float])], time: TimerangeDt, grid: any Gridable, interpolation: ReaderInterpolation?, nConcurrent: Int, bytesPerWorker: Int = 8 * 1024 * 1024) async throws -> (handle: FileHandle, timestamps: [Timestamp]?, transpose: Double, interpolation: Double, write: Double) {
        let nTime = interpolation == nil ? timesteps.count : time.count
        guard nConcurrent > 0, bytesPerWorker > 0, nTime > 0, dimensions == [grid.ny, grid.nx, nTime],
              chunks.count == 3, chunks.allSatisfy({ $0 > 0 }), chunks[2] == nTime,
              timesteps.allSatisfy({ $0.time >= 0 && $0.time < time.count && $0.data.count == grid.count }),
              Set(timesteps.lazy.map(\.time)).count == timesteps.count else { throw OmTimeAxisError.invalidTimesteps }
        // Accumulated fields can complete out of order. Sort references, never the grids.
        let samples = interpolation == nil ? timesteps.sorted { $0.time < $1.time } : timesteps
        let timestamps = interpolation == nil ? samples.map { time.range.lowerBound.add($0.time * time.dtSeconds) } : nil
        let writeStart = DispatchTime.now()
        let path = "\(OpenMeteo.tempDirectory)/\(UUID().uuidString).om"
        let fn = try FileHandle.createNewFile(file: path, overwrite: true, temporary: true)
        // These time series are consumed through the handle and never linked.
        // Unlink the named fallback on filesystems without O_TMPFILE.
        if try !fn.wasDeleted() {
            try FileManager.default.removeItem(atPath: "\(path)~")
        }
        let file = OmFileWriter(fn: fn, initialCapacity: 4 * 1024)
        let array = try file.prepareArray(type: Float.self, dimensions: dimensions.map(UInt64.init), chunkDimensions: chunks.map(UInt64.init), compression: compressionType, scale_factor: scalefactor, add_offset: 0)
        var writeTime = writeStart.timeElapsedSeconds()
        var transposeTime = 0.0
        var interpolationTime = 0.0
        // Round the worker budget down to complete spatial chunk rows.
        let rows = max(1, bytesPerWorker / (grid.nx * nTime * MemoryLayout<Float>.size * chunks[0])) * chunks[0]
        let blocks = stride(from: 0, to: grid.ny, by: rows).map { $0..<min($0 + rows, grid.ny) }
        let prepared = blocks.mapStream(nConcurrent: nConcurrent) { y in
            try Task.checkCancellation()
            let transposeStart = DispatchTime.now()
            let locations = y.lowerBound * grid.nx..<y.upperBound * grid.nx
            var data = Self.transpose(samples: samples, locations: locations, nTime: nTime, native: interpolation == nil)
            let transpose = transposeStart.timeElapsedSeconds()
            guard let interpolation else { return (rows: y.count, data: data.data, transpose: transpose, interpolation: 0.0) }
            let interpolationStart = DispatchTime.now()
            data.interpolateInplace(type: interpolation, time: time, grid: grid, locationRange: locations)
            return (rows: y.count, data: data.data, transpose: transpose, interpolation: interpolationStart.timeElapsedSeconds())
        }
        for try await block in prepared {
            transposeTime += block.transpose
            interpolationTime += block.interpolation
            let writeStart = DispatchTime.now()
            try await array.writeDataConcurrent(array: block.data, arrayDimensions: [UInt64(block.rows), UInt64(grid.nx), UInt64(nTime)], nConcurrent: nConcurrent)
            writeTime += writeStart.timeElapsedSeconds()
        }
        let finaliseStart = DispatchTime.now()
        let finalised = try array.finalise()
        let createdAt = try file.write(value: Timestamp.now().timeIntervalSince1970, name: "created_at", children: [])
        let root = try file.write(array: finalised, name: "", children: [createdAt])
        try file.writeTrailer(rootVariable: root)
        writeTime += finaliseStart.timeElapsedSeconds()
        return (fn, timestamps, transposeTime, interpolationTime, writeTime)
    }

    public func writeTemporary(compressionType: OmCompressionType, scalefactor: Float, all: [Float]) throws -> FileHandle {
        let file = "\(OpenMeteo.tempDirectory)/\(Int.random(in: 0..<Int.max)).om"
        try FileManager.default.removeItemIfExists(at: file)
        let fn = try FileHandle.createNewFile(file: file)
        try FileManager.default.removeItem(atPath: file)
        try all.writeOmFile(fn: fn, dimensions: dimensions, chunks: chunks, compression: compressionType, scalefactor: scalefactor)
        return fn
    }
}

extension Array where Element == Float {
    /// Write a given array as a 2D om file
    @discardableResult
    func writeOmFile(file: String, dimensions: [Int], chunks: [Int], compression: OmCompressionType = .pfor_delta2d_int16, scalefactor: Float = 1, createNetCdf: Bool = false) throws -> FileHandle {
        guard !FileManager.default.fileExists(atPath: file) else {
            fatalError("File exists already \(file)")
        }
        let writeFn = try FileHandle.createNewFile(file: file, overwrite: true, temporary: true)
        try writeOmFile(fn: writeFn, dimensions: dimensions, chunks: chunks, compression: compression, scalefactor: scalefactor)
        try writeFn.linkTemporary(file: file)

        if createNetCdf {
            let ncPath = file.replacingOccurrences(of: ".om", with: ".nc")
            let ncFile = try NetCDF.create(path: ncPath, overwriteExisting: true)
            let ncDimensions = try dimensions.enumerated().map {
                try ncFile.createDimension(name: "DIM\($0.offset)", length: $0.element)
            }
            var variable = try ncFile.createVariable(name: "data", type: Float.self, dimensions: ncDimensions)
            try variable.write(self)
        }
        return writeFn
    }

    /// Write the current array as an om file to an open file handle
    func writeOmFile(fn: FileHandle, dimensions: [Int], chunks: [Int], compression: OmCompressionType, scalefactor: Float, run: Timestamp? = nil, time: Timestamp? = nil) throws {
        guard dimensions.reduce(1, *) == self.count else {
            fatalError(#function + ": Array size \(self.count) does not match dimensions \(dimensions)")
        }
        let writeFile = OmFileWriter(fn: fn, initialCapacity: 4 * 1024)
        let writer = try writeFile.prepareArray(
            type: Float.self,
            dimensions: dimensions.map(UInt64.init),
            chunkDimensions: chunks.map(UInt64.init),
            compression: compression,
            scale_factor: scalefactor,
            add_offset: 0
        )
        try writer.writeData(array: self)
        let writerFinalised = try writer.finalise()
        let runTime: OmOffsetSize? = try run.map { try writeFile.write(value: $0.timeIntervalSince1970, name: "forecast_reference_time", children: []) }
        let validTime: OmOffsetSize? = try time.map { try writeFile.write(value: $0.timeIntervalSince1970, name: "time", children: []) }
        let coordinates = dimensions.count == 2 ? try writeFile.write(value: "lat lon", name: "coordinates", children: []) : nil
        let createdAt = try writeFile.write(value: Timestamp.now().timeIntervalSince1970, name: "created_at", children: [])
        let root = try writeFile.write(array: writerFinalised, name: "", children: [runTime, validTime, coordinates, createdAt].compactMap({$0}))
        try writeFile.writeTrailer(rootVariable: root)
    }

    /// Writes a new static file and queues its upload, if configured. Callers skip existing files.
    /// Retains caller isolation through the write so elevation-generating actors cannot interleave writes.
    nonisolated(nonsending) func writeStaticOmFile(file: OmFileType, grid: any Gridable, application: Application, uploadQueues: [S3UploadQueue], createNetCdf: Bool = false) async throws {
        try writeOmFile2D(file: file.getFilePath(), grid: grid, createNetCdf: createNetCdf)
        guard !uploadQueues.isEmpty else { return }
        let handle = try FileHandle.openFileReading(file: file.getFilePath())
        for queue in uploadQueues {
            let uploads = queue.startMultiPartUploads()
            await uploads.uploadMultipart(data: handle, objectName: file.getRelativeFilePathWithData(), lastModified: .now())
            await queue.finishMultiPartUploads(uploads)
        }
    }

    /// Write a spatial om file using grid dimensions and 20x20 chunks. Mostly used to write elevation files
    func writeOmFile2D(file: String, grid: any Gridable, chunk0: Int = 20, chunk1: Int = 20, compression: OmCompressionType = .pfor_delta2d_int16, scalefactor: Float = 1, createNetCdf: Bool = false) throws {
        let chunk0 = Swift.min(grid.ny, 20)
        try writeOmFile(file: file, dimensions: [grid.ny, grid.nx], chunks: [chunk0, 400 / chunk0], compression: compression, scalefactor: scalefactor, createNetCdf: createNetCdf)
    }
}
