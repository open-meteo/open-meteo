import Foundation
import OmFileIO

struct FullRunMetaJson: Codable {
    let reference_time: Date
    let created_at: Date
    let variables: [String]
    let valid_times: [String]

    /// Data temporal resolution in seconds. E.g. 3600 for 1-hourly data
    let temporal_resolution_seconds: Int
    
    /// Coordinate reference system WKT string with projection information like `PROJCRS["Stereographic",BASEGEOGCRS["WGS 84",...`
    let crs_wkt: String?
    
    // valid_times? Params like precipitation do not have the first step. Some MeteoFrance variables are also missing steps...
    
    private init?(domain: GenericDomain, run: Timestamp, validTimes: [Timestamp], variables: [String]) throws {
        self.variables = variables
        self.reference_time = run.toDate()
        self.created_at = Date()
        self.temporal_resolution_seconds = domain.dtSeconds
        self.crs_wkt = domain.grid.crsWkt2
        self.valid_times = validTimes.map(\.iso8601_YYYY_MM_dd_HH_mmZ)
    }
    
    static func write(domain: GenericDomain, run: Timestamp, validTimes: [Timestamp], variables: [String]) throws -> [(file: FullRunMetaFile, data: Data)] {
        guard let meta = try FullRunMetaJson(domain: domain, run: run, validTimes: validTimes, variables: variables) else {
            return []
        }
        let data = try meta.jsonEncodedData()
        let path = FullRunMetaFile.run(domain.domainRegistry, run)
        try path.createDirectory()
        try data.writeAtomic(path: path.getFilePath())
        let pathLatest = FullRunMetaFile.latest(domain.domainRegistry)
        try data.writeAtomic(path: pathLatest.getFilePath())
        return [
            (path, data),
            (pathLatest, data)
        ]
    }
}

enum FullRunMetaFile/*: RemoteFileManageableJson*/ {
    typealias Value = FullRunMetaJson
    
    case latest(DomainRegistry)
    case run(DomainRegistry, Timestamp)
    
    /*func revalidateEverySeconds(modificationTime: Timestamp?, now: Timestamp) -> Int {
        switch self {
        case .latest(_):
            return 30
        case .run(_, let run):
            return modificationTime == nil ? 30 : run > now.subtract(hours: 24) ? 5*60 : 24*3600
        }
    }*/
}

extension FullRunMetaFile: OmFileManagable {
    func getRelativeFilePathWithData() -> String {
        switch self {
        case .latest(let domainRegistry):
            return "data_run/\(domainRegistry.rawValue)/latest.json"
        case .run(let domainRegistry, let run):
            return "data_run/\(domainRegistry.rawValue)/\(run.format_directoriesYYYYMMddhhmm)/meta.json"
        }
    }
    
    typealias Payload = FullRunMetaJson
}

extension FullRunMetaJson: OmFilePayloadCodable {

}
