import Vapor
import SwiftNetCDF
import AsyncHTTPClient
import OmFileIO

/**
 Important: EUMETSAT LSA SAF data originally uses instantaneous solar radiation values every 15 minutes. However, each line has a scan time offset of 0-15 minutes.
 In Europe the offset is around 12 minutes. OpenMeteo corrects this scan time offset and stores backwards averaged 15 minutes values.
 For 15 minutes values, this difference is rather small, but we do the correction anyways.
 
 overview: https://lsa-saf.eumetsat.int/en/data/products/radiation/
 data: https://datalsasaf.lsasvcs.ipma.pt/PRODUCTS/MSG/MDSSFTD/NETCDF/2025/02/03/
 docs: https://nextcloud.lsasvcs.ipma.pt/s/QSABgnG4dZGBo5W?dir=undefined&path=%2FPUM-Product_User_Manual&openfile=27089
 */
struct EumetsatLsaSafDownload: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "domain")
        var domain: String

        @Option(name: "run")
        var run: String?

        @Flag(name: "create-netcdf")
        var createNetcdf: Bool

        @Option(name: "only-variables")
        var onlyVariables: String?

        @Option(name: "timeinterval", short: "t", help: "Timeinterval to download past forecasts. Format 20220101-20220131")
        var timeinterval: String?

        @Option(name: "username", help: "Username for data server")
        var username: String?

        @Option(name: "password", help: "Password for data server")
        var password: String?

        @Option(name: "concurrent", short: "c", help: "Number of concurrent download/conversion jobs")
        var concurrent: Int?

        @Option(name: "upload-s3-bucket", help: "Upload open-meteo database to an S3 bucket after processing")
        var uploadS3Bucket: String?
    }

    var help: String {
        "Download Eumetsat Sarah data"
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let uploadQueues = await context.application.s3SyncManager.getQueues(bucketsOpt: signature.uploadS3Bucket)
        let logger = context.application.logger
        let domain = try EumetsatLsaSafDomain.load(rawValue: signature.domain)
        let nConcurrent = signature.concurrent ?? 1

        guard let username = signature.username, let password = signature.password else {
            fatalError("Parameter username and password are required")
        }

        if let timeinterval = signature.timeinterval {
            let chunkDt = domain.omFileLength * domain.dtSeconds
            let timerange = try Timestamp.parseRange(yyyymmdd: timeinterval).toRange(dt: 86400).with(dtSeconds: domain.dtSeconds)
            for (_, runs) in timerange.groupedPreservedOrder(by: { $0.timeIntervalSince1970 / chunkDt }) {
                logger.info("Downloading runs \(runs.iso8601_YYYYMMdd)")
                let handles = try await runs.asyncFlatMap { run in
                    return try await downloadRun(application: context.application, run: run, domain: domain, username: username, password: password, uploadQueues: [])
                }
                try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: runs[0], handles: handles, concurrent: nConcurrent, writeUpdateJson: false, uploadQueues: [])
            }
            return
        }
        // every hour at 19 minutes past, all timesteps for the entire hour are published
        // cronjobs run every hour at 25 min past
        let lastTimestampFile = "\(domain.downloadDirectory)last.txt"
        let firstAvailableTimeStep = Timestamp.now().subtract(hours: 6).floor(toNearestHour: 1)
        let endTime = Timestamp.now().floor(toNearestHour: 1)
        let lastDownloadedTimeStep = ((try? String(contentsOfFile: lastTimestampFile, encoding: .utf8))?.toTimestamp())
        let startTime = lastDownloadedTimeStep?.add(domain.dtSeconds) ?? firstAvailableTimeStep
        guard startTime <= endTime else {
            logger.info("All steps already downloaded")
            return
        }
        let downloadRange = TimerangeDt(range: startTime ..< endTime, dtSeconds: domain.dtSeconds)
        logger.info("Downloading range \(downloadRange.prettyString())")
        let handles = try await downloadRange.asyncFlatMap { run in
            try await downloadRun(application: context.application, run: run, domain: domain, username: username, password: password, uploadQueues: uploadQueues)
        }
        if let last = handles.max(by: { $0.time.range.lowerBound < $1.time.range.lowerBound })?.time.range.lowerBound.subtract(seconds: domain.dtSeconds) {
            try FileManager.default.createDirectory(atPath: domain.downloadDirectory, withIntermediateDirectories: true)
            try "\(last.timeIntervalSince1970)".write(toFile: lastTimestampFile, atomically: true, encoding: .utf8)
        }
        try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: nil, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues)
    }

    fileprivate func downloadRun(application: Application, run: Timestamp, domain: EumetsatLsaSafDomain, username: String, password: String, uploadQueues: [S3UploadQueue]) async throws -> [GenericVariableHandle] {
        let logger = application.logger
        let curl = Curl(logger: logger, client: application.dedicatedHttpClient, retryError4xx: false)
        let nx = domain.grid.nx
        let ny = domain.grid.ny

        let server = "https://\(username):\(password)@datalsasaf.lsasvcs.ipma.pt"
        let url: String
        switch domain {
        case .msg:
            url = "\(server)/PRODUCTS/MSG/MDSSFTD/NETCDF/\(run.format_directoriesYYYYMMdd)/NETCDF4_LSASAF_MSG_MDSSFTD_MSG-Disk_\(run.format_YYYYMMddHHmm).nc"
        case .iodc:
            url = "\(server)/PRODUCTS/MSG-IODC/MDSSFTD/NETCDF/\(run.format_directoriesYYYYMMdd)/NETCDF4_LSASAF_MSG-IODC_MDSSFTD_IODC-Disk_\(run.format_YYYYMMddHHmm).nc"
        }

        // https://datalsasaf.lsasvcs.ipma.pt/PRODUCTS/MSG/MDSSFTD/NETCDF/2025/02/03/NETCDF4_LSASAF_MSG_MDSSFTD_MSG-Disk_202502031430.nc
        // https://datalsasaf.lsasvcs.ipma.pt/PRODUCTS/MSG-IODC/MDSSFTD/NETCDF/2025/01/01/NETCDF4_LSASAF_MSG-IODC_MDSSFTD_IODC-Disk_202501012315.nc
        let data: ByteBuffer
        do {
            data = try await curl.downloadInMemoryAsync(url: url, minSize: 0)
        } catch CurlError.fileNotFound {
            logger.warning("File not found, skipping")
            return []
        }
        guard data.readableBytes > 0 else {
            logger.warning("Empty file, skipping")
            return []
        }

        /// SEVIRI image scans are performed from South to North. Hence in Northern Europe the line acquisition time deviates from the slot time by approximately 12 minutes.
        /// OpenMeteo grids are ordered South to North, therefore the scan time should increase with the line number
        /// Europe is at scan line 2570 => (760-(3201-2570)/5) = 633 seconds
        /// Subtract dtSeconds because we forward project data
        let scanTimeDifferenceHours = (0..<3201 * 3201).map {
            let line = $0 / 3201
            return (760 - Double(3201 - line) / 5 - Double(domain.dtSeconds)) / 3600
        }

        guard let nc = try NetCDF.open(memory: data) else {
            fatalError("Could not open netcdf from memory")
        }
        
        // Generate surface elevation file if does not exist
        let surfaceElevationFileOm = domain.surfaceElevationFileOm
        if !surfaceElevationFileOm.exists() {
            guard let qc = try nc.getVariable(name: "quality_flag")?.asType(UInt8.self)?.read() else {
                fatalError("Could not open quality_flag")
            }
            // qc = 0 is sea, 255 outside domain
            // Mark sea grid cells as -999 and land as 9999
            var elevation: [Float] = qc.map {
                $0 == 255 ? .nan : $0 == 0 ? -999 : 9999
            }
            elevation.flipLatitude(nt: 1, ny: ny, nx: nx)
            try surfaceElevationFileOm.createDirectory()
            try await elevation.writeStaticOmFile(file: domain.surfaceElevationFileOm, grid: domain.grid, application: application, uploadQueues: uploadQueues)
        }
        
        guard var shortwave_radiation = try nc.getVariable(name: "DSSF_TOT")?.readAndScale() else {
            fatalError("Could not open variable DSSF_TOT")
        }
        shortwave_radiation.flipLatitude(nt: 1, ny: ny, nx: nx)
        guard var diffuse_fraction = try nc.getVariable(name: "FRACTION_DIFFUSE")?.readAndScale() else {
            fatalError("Could not open variable FRACTION_DIFFUSE")
        }
        diffuse_fraction.flipLatitude(nt: 1, ny: ny, nx: nx)

        /// We add 15 minutes to the downloaded timestamp. We use backwards averaged values while `run` refers to scan start time
        /// E.g. The 10:00 run contains values for Europe at around 10:15. We project data for an average value between 10:00 and 10:15.
        /// The final values is then stored in the 10:15 step.
        let time = run.add(domain.dtSeconds)
        
        let start = DispatchTime.now()
        let timerange = TimerangeDt(start: time, nTime: 1, dtSeconds: domain.dtSeconds)
        let direct_radiation = Self.convertScan(
            shortwave: &shortwave_radiation,
            diffuseFraction: diffuse_fraction,
            grid: domain.grid,
            locationRange: 0..<domain.grid.count,
            timerange: timerange,
            scanTimeDifferenceHours: scanTimeDifferenceHours
        )
        logger.info("conversion took \(start.timeElapsedPretty())")

        let writer = OmFileSplitter.makeSpatialWriter(domain: domain, nTime: 1)
        let sw = try await GenericVariableHandle(
            variable: EumetsatLsaSafVariable.shortwave_radiation,
            time: time,
            member: 0,
            fn: try writer.writeTemporary(compressionType: .pfor_delta2d_int16, scalefactor: EumetsatLsaSafVariable.shortwave_radiation.scalefactor, all: shortwave_radiation),
            domain: domain
        )
        let direct = try await GenericVariableHandle(
            variable: EumetsatLsaSafVariable.direct_radiation,
            time: time,
            member: 0,
            fn: try writer.writeTemporary(compressionType: .pfor_delta2d_int16, scalefactor: EumetsatLsaSafVariable.direct_radiation.scalefactor, all: direct_radiation),
            domain: domain
        )
        return [sw, direct]
    }

    /// Average the scan's total with Haurwitz, then partition it before rounding.
    /// Correcting the beam separately would change the retrieved diffuse fraction,
    /// particularly when the scan occurs close to sunset.
    static func convertScan(shortwave: inout [Float], diffuseFraction: consuming [Float], grid: any Gridable, locationRange: Range<Int>, timerange: TimerangeDt, scanTimeDifferenceHours: [Double]) -> [Float] {
        precondition(shortwave.count == diffuseFraction.count)
        Zensun.instantaneousSolarRadiationToBackwardsAverages(
            timeOrientedData: &shortwave,
            grid: grid,
            locationRange: locationRange,
            timerange: timerange,
            sunDeclinationCutOffDegrees: 1,
            scanTimeDifferenceHours: scanTimeDifferenceHours
        )

        // Reuse the fraction buffer for direct radiation. Nighttime fractions can be missing.
        for i in shortwave.indices {
            let fraction = min(max(diffuseFraction[i], 0), 1)
            diffuseFraction[i] = shortwave[i] == 0 ? 0 : shortwave[i] * (1 - fraction)
        }
        return diffuseFraction
    }
}

extension Variable {
    /// Following the climate convention use scale-factor and add-offset
    func readAndScale() throws -> [Float]? {
        let scaleFactor: Float = try getAttribute("scale_factor")?.readFloat() ?? 1
        let addOffset: Float = try getAttribute("add_offset")?.readFloat() ?? 0
        if let short = try self.asType(Int16.self)?.read() {
            if let fillValue: Int16? = try getAttribute("_FillValue")?.read() {
                return short.map {
                    return $0 == fillValue ? Float.nan : Float($0) * scaleFactor + addOffset
                }
            }
            return short.map {
                return Float($0) * scaleFactor + addOffset
            }
        }
        fatalError("Could not scale variable")
    }
}

extension Attribute {
    func readFloat() throws -> Float? {
        if let value: Float = try read() {
            return value
        }
        if let value: Double = try read() {
            return Float(value)
        }
        return nil
    }
}
