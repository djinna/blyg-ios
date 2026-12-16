import CoreLocation
import Foundation
import ImageIO

/// When and where a photo was taken, read from its EXIF and GPS data. Read from the original file:
/// `PhotoPrep` drops all of it when it re-encodes.
nonisolated struct PhotoMetadata: Sendable {
    var date: Date?
    /// The photo's own offset, when it records one: the stamp shows the clock where it was taken.
    var timeZone: TimeZone?
    var coordinate: CLLocationCoordinate2D?

    static func read(from data: Data) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any] else {
            return PhotoMetadata()
        }
        return read(properties: properties)
    }

    /// ImageIO's property dictionary, which is also what the system camera hands back beside its picture.
    static func read(properties: [String: Any]) -> PhotoMetadata {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]

        var result = PhotoMetadata()

        // EXIF stores local wall-clock time plus (on recent phones) a UTC offset.
        let dateString = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String
            ?? exif?[kCGImagePropertyExifDateTimeDigitized as String] as? String
            ?? tiff?[kCGImagePropertyTIFFDateTime as String] as? String
        let offsetString = exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String
            ?? exif?[kCGImagePropertyExifOffsetTime as String] as? String
        let offset = offsetString.flatMap(parseOffset)
        if let dateString {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatter.timeZone = offset ?? .current
            result.date = formatter.date(from: dateString)
            result.timeZone = offset
        }

        if let gps,
           let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
           let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double {
            let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String ?? "N"
            let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String ?? "E"
            let coordinate = CLLocationCoordinate2D(
                latitude: latitudeRef.uppercased() == "S" ? -latitude : latitude,
                longitude: longitudeRef.uppercased() == "W" ? -longitude : longitude
            )
            if CLLocationCoordinate2DIsValid(coordinate), !(coordinate.latitude == 0 && coordinate.longitude == 0) {
                result.coordinate = coordinate
            }
        }
        return result
    }

    /// "+05:30" or "-07:00".
    private static func parseOffset(_ string: String) -> TimeZone? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard let sign = trimmed.first, sign == "+" || sign == "-" else { return nil }
        let parts = trimmed.dropFirst().split(separator: ":")
        // Checked before the arithmetic, which would trap on a huge number. No zone is further than 14 hours out.
        guard let hours = Int(parts.first ?? ""), (0...14).contains(hours),
              let minutes = parts.count > 1 ? Int(parts[1]) : 0, (0..<60).contains(minutes) else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}
