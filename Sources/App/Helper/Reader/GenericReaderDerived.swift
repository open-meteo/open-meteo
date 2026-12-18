import Foundation
import Vapor

/// The required functions to implement a reader that provides derived variables
protocol GenericReaderDerived: GenericReaderProtocol {
    associatedtype Derived: RawRepresentableString
    associatedtype ReaderNext: GenericReaderProtocol

    var reader: ReaderNext { get }

    func getPrepared(derived: Derived, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead
}

/// Options for reader construction and derived calculations
struct GenericReaderOptions {
    /// Tilt of a solar panel for GTI calculation. 0° horizontal, 90° vertical.
    var tilt: Float

    /// Azimuth of a solar panel for GTI calculation. 0° south, -90° east, 90° west
    var azimuth: Float
    
    /// Run selected before reader construction (including an automatically resolved latest run).
    var run: IsoDateTime?

    func validateRun(domain: any GenericDomain) async throws {
        guard let run else { return }
        guard try await domain.isRunAvailable(run: run.toTimestamp()) else {
            throw ForecastApiError.modelRunUnavailable(model: domain.domainRegistry, run: run.toTimestamp())
        }
    }

    public init(tilt: Float? = nil, azimuth: Float? = nil, run: IsoDateTime? = nil) throws {
        /// Tilt of a solar panel for GTI calculation. 0° horizontal, 90° vertical. Throws out of bounds error.
        if let tilt {
            guard tilt.isNaN || (tilt >= 0 && tilt <= 90) else {
                throw ForecastApiError.generic(message: "Parameter `&tilt=` must be within 0° and 90°")
            }
        }
        /// Azimuth of a solar panel for GTI calculation. 0° south, -90° east, 90° west. Throws out of bounds error.
        if let azimuth {
            guard azimuth.isNaN || (azimuth >= -180 && azimuth <= 180) else {
                throw ForecastApiError.generic(message: "Parameter `&azimuth=` must be within -180° and 180°")
            }
        }
        self.tilt = tilt ?? 0
        self.azimuth = azimuth ?? 0
        self.run = run
    }
}

extension GenericReaderDerived {
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        reader.visitGridPoints(visit)
    }

    var modelLat: Float {
        reader.modelLat
    }

    /*var domain: ReaderNext.Domain {
        return reader.domain
    }*/

    var modelLon: Float {
        reader.modelLon
    }

    var modelElevation: ElevationOrSea {
        reader.modelElevation
    }

    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }

    var targetElevation: Float {
        reader.targetElevation
    }

    func getPrepared(variable: VariableOrDerived<ReaderNext.MixingVar, Derived>, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        switch variable {
        case .raw(let raw):
            return reader.getPrepared(variable: raw, time: time, in: context)
        case .derived(let derived):
            return getPrepared(derived: derived, time: time, in: context)
        }
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.getStatic(type: type)
    }
}
