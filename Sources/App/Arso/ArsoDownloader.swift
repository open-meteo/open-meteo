import Foundation
import Vapor
import OmFileFormat
import OmFileIO
@preconcurrency import SwiftEccodes

/// Download ARSO Slovenia ALADIN NWP and INCA nowcast runs.
///
/// Domains:
/// - `aladin_slovenia_4km`: 73 hourly GRIB1 files (`nwp_{YYYYMMDD}-{HH}00.zip`, step 0 includes static `HSURF`, precip accumulated from run start).
/// - `inca_slovenia_1km`: 1 multi-message GRIB1 file (`nowcast_{YYYYMMDD}-{HH}00.zip`, +0..+6h 2 m temp & 10 m wind).
/// - `inca_slovenia_1km_30min`: 1 multi-message GRIB1 file (`nowcast_30min_{YYYYMMDD}-{HHmm}.zip`, +0..+60m precip & clear sky).
struct ArsoDownload: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "domain")
        var domain: String

        @Option(name: "run")
        var run: String?

        @Flag(name: "create-netcdf")
        var createNetcdf: Bool

        @Option(name: "only-variables")
        var onlyVariables: String?

        @Option(name: "upload-s3-bucket", help: "Upload open-meteo database to an S3 bucket after processing")
        var uploadS3Bucket: String?

        @Option(name: "concurrent", short: "c", help: "Number of concurrent download/conversion jobs")
        var concurrent: Int?

        @Flag(name: "skip-timeseries")
        var skipTimeseries: Bool
    }

    var help: String {
        "Download ARSO Slovenia ALADIN and INCA nowcast models"
    }

    enum Error: Swift.Error {
        case noGribFilesInArchive(String)
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let uploadQueues = await context.application.s3SyncManager.getQueues(bucketsOpt: signature.uploadS3Bucket)
        let start = DispatchTime.now()
        let logger = context.application.logger
        let domain = try ArsoDomain.load(rawValue: signature.domain)

        let run = try signature.run.flatMap(Timestamp.fromRunHourOrYYYYMMDD) ?? domain.lastRun
        let onlyVariablesRaw = signature.onlyVariables.map { [$0] }
        let onlyVariables: Set<String>?
        switch domain {
        case .aladin_slovenia_4km:
            onlyVariables = try ArsoVariable.load(commaSeparatedOptional: onlyVariablesRaw).map { Set($0.map(\.rawValue)) }
        case .inca_slovenia_1km:
            onlyVariables = try ArsoIncaVariable.load(commaSeparatedOptional: onlyVariablesRaw).map { Set($0.map(\.rawValue)) }
        case .inca_slovenia_1km_30min:
            onlyVariables = try ArsoInca30MinVariable.load(commaSeparatedOptional: onlyVariablesRaw).map { Set($0.map(\.rawValue)) }
        }
        let nConcurrent = signature.concurrent ?? 1

        logger.info("Downloading domain '\(domain.rawValue)' run '\(run.iso8601_YYYY_MM_dd_HH_mm)'")

        let handles = try await download(application: context.application, domain: domain, run: run, onlyVariables: onlyVariables, concurrent: nConcurrent, uploadQueues: uploadQueues)
        try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: run, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues, generateTimeSeries: !signature.skipTimeseries)

        logger.info("Finished in \(start.timeElapsedPretty())")
    }

    func download(application: Application, domain: ArsoDomain, run: Timestamp, onlyVariables: Set<String>?, concurrent: Int, uploadQueues: [S3UploadQueue]) async throws -> [GenericVariableHandle] {
        let logger = application.logger
        let deadLineHours: Double = 4
        Process.alarm(seconds: Int(deadLineHours + 1) * 3600)
        defer { Process.alarm(seconds: 0) }

        let nx = domain.grid.nx
        let ny = domain.grid.ny
        let curl = Curl(logger: logger, client: application.dedicatedHttpClient, deadLineHours: deadLineHours)

        let zipName = domain.zipFileName(run: run)
        let zipFile = "\(domain.downloadDirectory)\(zipName)"
        let extractDir = "\(domain.downloadDirectory)\(domain.rawValue)_\(run.format_YYYYMMddHHmm)/"

        try FileManager.default.createDirectory(atPath: domain.downloadDirectory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: extractDir)
        defer {
            try? FileManager.default.removeItemIfExists(at: zipFile)
            try? FileManager.default.removeItem(atPath: extractDir)
        }

        let url = domain.zipUrl(run: run)
        try await curl.download(url: url, toFile: zipFile, bzip2Decode: false)
        try FileManager.default.createDirectory(atPath: extractDir, withIntermediateDirectories: true)
        try Process.spawn(cmd: "unzip", args: ["-qo", zipFile, "-d", extractDir])

        let gribFiles = try FileManager.default.contentsOfDirectory(atPath: extractDir)
            .filter { $0.hasSuffix(".grb") }
            .sorted()
        guard !gribFiles.isEmpty else {
            throw Error.noGribFilesInArchive(url)
        }

        let generateElevationFile = domain.domainRegistryStatic != nil && !FileManager.default.fileExists(atPath: domain.surfaceElevationFileOm.getFilePath())
        let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: true, realm: nil, logger: logger)
        let deaverager = GribDeaverager()

        // Files are processed in chronological forecast-step order so GribDeaverager can
        // deaccumulate total precipitation directly without out-of-order buffering.
        for fileName in gribFiles {
            let filePath = "\(extractDir)\(fileName)"
            for message in try SwiftEccodes.getMessages(fileName: filePath, multiSupport: true) {
                guard let indicatorOfParameter = message.getLong(attribute: "indicatorOfParameter"),
                      let typeOfLevel = message.get(attribute: "typeOfLevel"),
                      let level = message.getLong(attribute: "level") else {
                    logger.warning("Skipping GRIB message with missing parameter metadata in \(fileName)")
                    continue
                }

                // ALADIN step 0 carries surface geopotential (m²/s²); write static HSURF once if absent.
                if domain == .aladin_slovenia_4km, indicatorOfParameter == 6, typeOfLevel == "surface", level == 0 {
                    if generateElevationFile && !FileManager.default.fileExists(atPath: domain.surfaceElevationFileOm.getFilePath()) {
                        try domain.surfaceElevationFileOm.createDirectory()
                        var grib2d = GribArray2D(nx: nx, ny: ny)
                        try grib2d.load(message: message, shift180LongitudeAndFlipLatitudeIfRequired: true)
                        grib2d.array.data.multiplyAdd(multiply: 1 / 9.80665, add: 0)
                        logger.info("Writing elevation file (\(grib2d.array.data.count) grid points)")
                        try await grib2d.array.data.writeStaticOmFile(file: domain.surfaceElevationFileOm, grid: domain.grid, application: application, uploadQueues: uploadQueues)
                    }
                    continue
                }

                guard let param = ArsoGribParameter.fromGrib(domain: domain, indicatorOfParameter: indicatorOfParameter, typeOfLevel: typeOfLevel, level: level) else {
                    continue
                }

                if let onlyVariables, !onlyVariables.contains(param.variable.rawValue) {
                    continue
                }

                let timestamp = try message.getValidTimestamp()
                var grib2d = GribArray2D(nx: nx, ny: ny)
                try grib2d.load(message: message, shift180LongitudeAndFlipLatitudeIfRequired: true)

                if let fma = param.multiplyAdd {
                    grib2d.array.data.multiplyAdd(multiply: fma.multiply, add: fma.add)
                }

                if param.isAccumulated {
                    let stepType = message.get(attribute: "stepType") ?? "accum"
                    let stepRange = message.get(attribute: "stepRange") ?? ""
                    guard await deaverager.deaccumulateIfRequired(variable: param.variable, member: 0, stepType: stepType, stepRange: stepRange, grib2d: &grib2d, nConcurrent: concurrent) else {
                        continue
                    }
                }

                try await writer.write(time: timestamp, member: 0, variable: param.variable, data: grib2d.array.data)
            }
        }

        await curl.printStatistics()
        return try await writer.finalise(application: application, completed: true, validTimes: nil, uploadQueues: uploadQueues)
    }
}
