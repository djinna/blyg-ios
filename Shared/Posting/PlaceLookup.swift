import CoreLocation
import MapKit

/// A place's short name, from Apple's geocoder. It needs no location permission: the coordinates are the photo's.
nonisolated enum PlaceLookup {
    static let noName = "Couldn't find a place name"

    static func name(for location: CLLocation) async -> String? {
        // The last point before the coordinates leave the phone.
        guard !Task.isCancelled else { return nil }
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location),
                  let item = try? await request.mapItems.first else { return nil }
            return item.addressRepresentations?.cityWithContext
        }
        return await geocoderName(for: location)
    }

    /// iOS 18 to 25.
    static func geocoderName(for location: CLLocation) async -> String? {
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        return name(locality: mark.locality ?? mark.subAdministrativeArea, area: mark.administrativeArea,
                    countryCode: mark.isoCountryCode)
    }

    /// "City, state" where addresses are written that way, else "City, country code".
    static func name(locality: String?, area: String?, countryCode: String?) -> String? {
        guard let locality, !locality.isEmpty else { return nil }
        let context = ["US", "CA", "AU"].contains(countryCode ?? "") ? area : countryCode
        guard let context, !context.isEmpty, context != locality else { return locality }
        return "\(locality), \(context)"
    }
}
