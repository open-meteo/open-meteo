import Foundation
import Vapor

struct DemController {
    func query(_ req: Request) async throws -> Response {
        OmMetrics.requestsElevationApiTotal.add(1, ordering: .relaxed)
        guard OmMetrics.requestsRunning.load(ordering: .relaxed) <= RateLimiter.concurrencyLimitTotal else {
            OmMetrics.requestsServiceOverloadedTotal.add(1, ordering: .relaxed)
            throw RateLimitError.serviceOverloaded
        }
        return try await req.withApiParameter("api") { _, params in
            let latitude = params.latitude
            let longitude = params.longitude

            guard latitude.count == longitude.count else {
                throw ForecastApiError.latitudeAndLongitudeCountMustBeTheSame
            }
            guard !latitude.isEmpty else {
                throw ForecastApiError.latitudeAndLongitudeNotEmpty
            }
            guard latitude.count <= 100 else {
                throw ForecastApiError.latitudeAndLongitudeMaximum(max: 100)
            }
            try zip(latitude, longitude).forEach { latitude, longitude in
                if latitude > 90 || latitude < -90 || latitude.isNaN {
                    throw ForecastApiError.latitudeMustBeInRangeOfMinus90to90(given: latitude)
                }
                if longitude > 180 || longitude < -180 || longitude.isNaN {
                    throw ForecastApiError.longitudeMustBeInRangeOfMinus180to180(given: longitude)
                }
            }
            return DemResponder(latitude: latitude, longitude: longitude, lengthUnit: params.length_unit)
        }
    }

    /// Elevation is in metres. `length_unit=imperial` returns whole feet, as the elevation model is only accurate to a few metres
    static func convert(elevation: [Float], lengthUnit: LengthUnit?) -> [Float] {
        guard lengthUnit == .imperial else { return elevation }
        return elevation.map { ($0 * 3.280839895).rounded() }
    }
}

fileprivate struct DemResponder: ForecastapiResponder {
    let latitude: [Float]
    let longitude: [Float]
    let lengthUnit: LengthUnit?

    func calculateQueryWeight() -> Float {
        return Float(latitude.count)
    }

    func response(format: ForecastResultFormatWithOptions?, concurrencySlot: Int?, prefetchLookAhead: Int, logger: Logger) async throws -> Response {
        let elevation = try await zip(latitude, longitude).asyncMap { latitude, longitude in
            try await Dem90.read(lat: latitude, lon: longitude)
        }
        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/json")
        return Response(status: .ok, headers: headers, body: .init(string: """
           {"elevation":\(DemController.convert(elevation: elevation, lengthUnit: lengthUnit))}
           """))
    }
}
