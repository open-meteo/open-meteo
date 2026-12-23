import Foundation
import OmFileIO
import OmTime
import Synchronization

typealias OmFileSystemManager = OmFileSystem<OpenMeteoFileTree>

extension OmFileSystem where Root == OpenMeteoFileTree {
    private static let initialized = Atomic(false)
    static let instance: OmFileSystemManager = {
        var paths = ["data": OpenMeteo.dataDirectory]
        paths["data_run"] = OpenMeteo.dataRunDirectory
        paths["data_spatial"] = OpenMeteo.dataSpatialDirectory
        let manager = try! OmFileSystemManager(paths: paths, server: OpenMeteo.remoteDataDirectory.map {
            S3ServerHealth(client: .sharedRemoteData, logger: .init(label: "RemoteData"), servers: $0)
        })
        initialized.store(true, ordering: .releasing)
        return manager
    }()

    /// Background refresh must not initialize storage for commands that do not use it.
    static var isInitialized: Bool {
        initialized.load(ordering: .acquiring)
    }

    struct Variable: Sendable {
        let name: String
        let ensembleMember: Int
        let previousDay: Int

        var directoryName: String {
            var result = name
            if previousDay > 0 {
                result += "_previous_day"
                result += String(previousDay)
            }
            if ensembleMember > 0 {
                result += "_member"
                result += ensembleMember.zeroPadded(len: 2)
            }
            return result
        }
    }

    /// The common path walks only the actor-owned typed nodes. No path splitting,
    /// directory snapshots, or cross-actor metadata checks are needed on a hit.
    func files(domain: DomainRegistry, variable: Variable) async throws -> OpenMeteoFileTree.VariableFiles<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        let name = variable.directoryName
        let data = root.data
        if ready(root, now), ready(data, now),
           let model = data.children[domain], ready(model, now),
           let leaf = model.children[name], ready(leaf, now) {
            return leaf.files
        }
        try await refresh(root, now)
        try await refresh(data, now)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now)
        guard let leaf = model.children[name] else { return nil }
        try await refresh(leaf, now)
        return leaf.files
    }

    private func staticFiles(domain: DomainRegistry, remote: Bool) async throws -> OpenMeteoFileTree.StaticFiles? {
        let now = Timestamp.now()
        let data = root.data
        if ready(root, now, remote), ready(data, now, remote),
           let model = data.children[domain], ready(model, now, remote),
           let files = model.staticFiles, ready(files, now, remote) {
            return files
        }
        try await refresh(root, now, remote)
        try await refresh(data, now, remote)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now, remote)
        guard let files = model.staticFiles else { return nil }
        try await refresh(files, now, remote)
        return files
    }

    private func staticFile(domain: DomainRegistry, variable: ReaderStaticVariable, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        guard let files = try await staticFiles(domain: domain, remote: remote) else { return nil }
        switch variable {
        case .elevation: return files.elevation
        case .soilType: return files.soilType
        }
    }

    nonisolated func getStaticFile(domain: DomainRegistry, variable: ReaderStaticVariable) async throws -> OmFileLocalRemoteOmReader? {
        if let payload = try await staticFile(domain: domain, variable: variable, remote: false)?.withLocal({ $0 }) {
            return payload
        }
        guard server != nil else { return nil }
        return try await staticFile(domain: domain, variable: variable, remote: true)?.remote?.with { (payload: OmFileLocalRemoteOmReader) in payload }
    }

    func latitudeLine(_ latitude: Int, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        try await staticFiles(domain: .copernicus_dem90, remote: remote)?.latitudeLines[latitude]
    }

    nonisolated func withLatitudeLine<R>(_ latitude: Int, _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        if let result = try await latitudeLine(latitude, remote: false)?.withLocal(fn) { return result }
        guard server != nil else { return nil }
        return try await latitudeLine(latitude, remote: true)?.remote?.with(fn: fn)
    }

    private func runFile(domain: DomainRegistry, run: Timestamp, variable: String, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        let (y, m, d) = run.utcDateComponents
        try await refresh(root, now, remote)
        let models = root.dataRun
        try await refresh(models, now, remote)
        guard let model = models.children[domain] else { return nil }
        try await refresh(model, now, remote)
        guard let year = model.children[y] else { return nil }
        try await refresh(year, now, remote)
        guard let month = year.children[m] else { return nil }
        try await refresh(month, now, remote)
        guard let day = month.children[d] else { return nil }
        try await refresh(day, now, remote)
        guard let files = day.children[run] else { return nil }
        try await refresh(files, now, remote)
        return files.variables[variable]
    }

    nonisolated func withRun<R>(domain: DomainRegistry, run: IsoDateTime, variable: String,
                                _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        let timestamp = run.toTimestamp()
        if let result = try await runFile(domain: domain, run: timestamp, variable: variable, remote: false)?.withLocal(fn) {
            return result
        }
        guard server != nil else { return nil }
        return try await runFile(domain: domain, run: timestamp, variable: variable, remote: true)?.remote?.with(fn: fn)
    }
}
