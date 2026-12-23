import OmFileFormat
import Vapor

/// An initialized native domain retaining its grid mapping and decoded elevations until restart.
struct IconNativeDomain: GenericDomain, CustomStringConvertible {
    let definition: IconNativeDomains
    let nativeGrid: IconNativeGrid

    init(definition: IconNativeDomains, nativeGrid: IconNativeGrid) {
        self.definition = definition
        self.nativeGrid = nativeGrid
    }

    var grid: any Gridable { nativeGrid }
    var description: String { definition.rawValue }
    var domainRegistry: DomainRegistry { definition.domainRegistry }
    var domainRegistryStatic: DomainRegistry? { definition.domainRegistryStatic }
    var dtSeconds: Int { definition.dtSeconds }
    var updateIntervalSeconds: Int { definition.updateIntervalSeconds }
    var masterTimeRange: Range<Timestamp>? { definition.masterTimeRange }
    var omFileLength: Int { definition.omFileLength }
    var countEnsembleMember: Int { definition.countEnsembleMember }
    var generateFullRun: Bool { definition.generateFullRun }
    var generateTimeSeries: Bool { definition.generateTimeSeries }
}

extension IconNativeDomain {
    init(definition: IconNativeDomains) async throws {
        var grid = try await definition.nativeGridFile.load()
        let payload = try? await OmFileSystemManager.instance.getStaticFile(
            domain: definition.domainRegistryStatic ?? definition.domainRegistry, variable: .elevation
        )
        let elevations: ElevationValues?
        if let payload {
            elevations = try await ElevationValues(decoded: payload.reader.read(), expectedCount: grid.nx)
        } else {
            elevations = nil
        }
        grid.elevations = elevations
        self.init(definition: definition, nativeGrid: grid)
    }
}

actor IconNativeDomainCache {
    /// The cache actor appends in place while the shared grid loads.
    private final class Waiters {
        var queue = [CheckedContinuation<IconNativeDomain, Error>]()
    }

    private enum State {
        case loading(Waiters)
        case loaded(IconNativeDomain)
        case error(any Error)
    }

    private var cache = [IconNativeDomains: State]()

    func load(_ definition: IconNativeDomains) async throws -> IconNativeDomain {
        let resourceDefinition = definition.staticResourceDomain
        switch cache[resourceDefinition] {
        case .loaded(let domain):
            return IconNativeDomain(definition: definition, nativeGrid: domain.nativeGrid)
        case .loading(let waiters):
            let domain = try await withCheckedThrowingContinuation { waiters.queue.append($0) }
            return IconNativeDomain(definition: definition, nativeGrid: domain.nativeGrid)
        case .error(let error):
            throw error
        case nil:
            break
        }

        let waiters = Waiters()
        cache[resourceDefinition] = .loading(waiters)
        do {
            let domain = try await IconNativeDomain(definition: resourceDefinition)
            cache[resourceDefinition] = .loaded(domain)
            for continuation in waiters.queue {
                continuation.resume(returning: domain)
            }
            return IconNativeDomain(definition: definition, nativeGrid: domain.nativeGrid)
        } catch {
            cache[resourceDefinition] = .error(error)
            for continuation in waiters.queue {
                continuation.resume(throwing: error)
            }
            throw error
        }
    }
}
