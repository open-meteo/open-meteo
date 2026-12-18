import Foundation

/// All consumers of a grid point share a typed preparation until the batch is sealed.
final class GenericReaderCached<Domain: GenericDomain, Variable: GenericVariable>: GenericReaderProtocol {
    let reader: GenericReader<Domain, Variable>

    func preparation(in batch: ReadBatch) -> ReaderPreparation {
        batch.native.plan(for: self)
    }

    var position: Int { reader.position }

    /// Elevation of the grid point
    var modelElevation: ElevationOrSea {
        return reader.modelElevation
    }

    /// The desired elevation. Used to correct temperature forecasts
    var targetElevation: Float {
        return reader.targetElevation
    }

    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        reader.visitGridPoints(visit)
    }

    /// Latitude of the grid point
    var modelLat: Float {
        return reader.modelLat
    }

    /// Longitude of the grid point
    var modelLon: Float {
        return reader.modelLon
    }

    /// Domain used by the underlying reader
    var domain: Domain {
        return reader.domain
    }

    var modelDtSeconds: Int {
        return reader.modelDtSeconds
    }

    public init(reader: GenericReader<Domain, Variable>) {
        self.reader = reader
    }

    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        reader.getPrepared(variable: variable, time: time) { source in
            preparation(in: context).resolve(variable: variable, time: source, eager: context.eager) {
                reader.register(variable: variable, time: source, in: context)
            }
        }
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.getStatic(type: type)
    }
}

extension GenericReaderCached {
    final class ReaderPreparation {
        private struct Key: Hashable {
            let variable: Variable
            // Members stored in separate files cannot be combined.
            let member: Int
            let members: Int
            let previousDay: Int
        }

        private var windows: [Key: ReadWindows<NativeRead>] = [:]

        func resolve(variable: Variable, time: TimerangeDtAndSettings, eager: Bool, create: () -> NativeRead) -> NativeRead {
            let key = Key(variable: variable, member: time.ensembleMember, members: time.ensemble.count, previousDay: time.previousDay)
            return windows[key, default: .init()].resolve(include: { existing in
                // Compare native indices so calendar months of unequal length also merge.
                let requested = time.time.toIndexTime()
                let range = existing.time.toIndexTime()
                guard range.lowerBound <= requested.upperBound, requested.lowerBound <= range.upperBound else { return false }
                existing.include(time.time, eager: eager)
                return true
            }, merge: { candidate, target in
                candidate.merge(into: target)
                return true
            }, create: create)
        }
    }
}
