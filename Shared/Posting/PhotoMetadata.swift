import AVFoundation
import CoreLocation
import Foundation
import ImageIO

/// When and where a photo or video was taken, read from a photo's EXIF and GPS data or from what a camera writes in a
/// video. Read from the original file: `PhotoPrep` and `ClipPrep` drop all of it.
nonisolated struct PhotoMetadata: Sendable {
    var date: Date?
    /// The file's own offset, when it records one: the stamp shows the clock where it was taken.
    var timeZone: TimeZone?
    var coordinate: CLLocationCoordinate2D?

    static func read(from data: Data) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any] else {
            return PhotoMetadata()
        }
        return read(properties: properties)
    }

    /// ImageIO's property dictionary.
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
            result.date = date(dateString, in: offset ?? .current)
            result.timeZone = offset
        }

        if let gps,
           let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
           let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double {
            let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String ?? "N"
            let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String ?? "E"
            result.coordinate = coordinate(latitudeRef.uppercased() == "S" ? -latitude : latitude,
                                           longitudeRef.uppercased() == "W" ? -longitude : longitude)
        }
        return result
    }

    /// What a camera writes in a video about when and where. The date the file itself was made isn't used: in a copy or an
    /// export, that's when it was copied.
    static func read(from asset: AVAsset) async -> PhotoMetadata {
        var result = PhotoMetadata()
        guard let items = try? await asset.load(.metadata) else { return result }
        func words(_ identifiers: [AVMetadataIdentifier]) async -> [String] {
            var found: [String] = []
            for item in identifiers.flatMap({ AVMetadataItem.metadataItems(from: items, filteredByIdentifier: $0) }) {
                if let words = try? await item.load(.stringValue) { found.append(words) }
            }
            return found
        }
        if let filmed = await words([.quickTimeMetadataCreationDate, .quickTimeUserDataCreationDate]).lazy.compactMap(filmingDate).first {
            (result.date, result.timeZone) = filmed
        }
        result.coordinate = await words([.quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709]).lazy.compactMap(filmingPlace).first
        return result
    }

    /// "2026-12-06T16:31:00-0800". An offset that can't be read is no offset, as in a photo; "Z" gives the moment but not
    /// the clock where it was filmed. A day with no time is no date.
    static func filmingDate(_ words: String) -> (date: Date, timeZone: TimeZone?)? {
        guard let match = words.trimmingCharacters(in: .whitespacesAndNewlines)
            .wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.\d+)?(.*)/) else { return nil }
        let isUTC = match.5 == "Z"
        let offset = isUTC ? .gmt : parseOffset(match.5.contains(":") ? String(match.5) : "\(match.5.prefix(3)):\(match.5.dropFirst(3))")
        guard let date = date("\(match.1):\(match.2):\(match.3) \(match.4)", in: offset ?? .current) else { return nil }
        return (date, isUTC ? nil : offset)
    }

    /// ISO 6709 in degrees, as cameras write it: "+34.0083-118.4987/", perhaps with a height.
    static func filmingPlace(_ words: String) -> CLLocationCoordinate2D? {
        guard let match = words.prefixMatch(of: /([+-]\d{2}(?:\.\d+)?)([+-]\d{3}(?:\.\d+)?)(?:[+-]|\/|$)/),
              let latitude = Double(match.1), let longitude = Double(match.2) else { return nil }
        return coordinate(latitude, longitude)
    }

    /// 0, 0 is what a camera with no fix writes.
    private static func coordinate(_ latitude: Double, _ longitude: Double) -> CLLocationCoordinate2D? {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) && !(latitude == 0 && longitude == 0) ? coordinate : nil
    }

    /// EXIF's "2026:12:06 16:31:00".
    private static func date(_ words: String, in timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.timeZone = timeZone
        return formatter.date(from: words)
    }

    /// "+05:30" or "-07:00", and nothing else.
    private static func parseOffset(_ string: String) -> TimeZone? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        // No zone is further than 14 hours out.
        guard let match = trimmed.wholeMatch(of: /([+-])([0-9]{2}):([0-9]{2})/),
              let hours = Int(match.2), hours <= 14, let minutes = Int(match.3), minutes < 60 else { return nil }
        return TimeZone(secondsFromGMT: (hours * 3600 + minutes * 60) * (match.1 == "-" ? -1 : 1))
    }
}
