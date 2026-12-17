import ImageIO
import Testing
import UIKit
@testable import Blyg

/// A photo taken in Blyglet keeps its date and carries no place (the approved camera plan); the photo stamp
/// reads the date from this file.
@MainActor
struct CameraPhotoTests {
    /// The camera held upright: the sensor's landscape pixels, turned by the image's orientation.
    private func shot() -> UIImage {
        let size = CGSize(width: 400, height: 300)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let flat = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return UIImage(cgImage: flat.cgImage!, scale: 1, orientation: .right)
    }

    private func properties(_ data: Data) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    private func dateTaken(_ properties: [String: Any]) -> String? {
        (properties["{Exif}"] as? [String: Any])?["DateTimeOriginal"] as? String
    }

    @Test func aTakenPhotoKeepsItsDateAndOrientationAndHasNoLocation() async throws {
        nonisolated(unsafe) let metadata: [String: Any] = [
            "{Exif}": ["DateTimeOriginal": "2026:12:01 10:30:00"],
            "{TIFF}": ["DateTime": "2026:12:01 10:30:00", "Make": "Apple"],
            "{GPS}": ["Latitude": 51.5, "LatitudeRef": "N", "Longitude": 0.1, "LongitudeRef": "W"],
        ]
        let file = try #require(await CameraPhoto.prepare(shot(), metadata: metadata))
        let kept = try properties(file)
        #expect(dateTaken(kept) == "2026:12:01 10:30:00")
        #expect(kept["{GPS}"] == nil)
        #expect(UIImage(data: file)?.size == CGSize(width: 300, height: 400), "upright, at full size")

        let upload = try PickedPhoto(takenFile: file).upload
        #expect(UIImage(data: upload.data)?.size == CGSize(width: 300, height: 400))
        #expect(try properties(upload.data)["{GPS}"] == nil)
    }

    @Test func aShotWithNoRecordedDateGetsTheMomentItWasTaken() throws {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 12, 16, 16, 5, 9)
        let now = try #require(Calendar(identifier: .gregorian).date(from: parts))
        let data = try #require(CameraPhoto.data(from: shot(), metadata: [:], now: now))
        #expect(try dateTaken(properties(data)) == "2026:12:16 16:05:09")
    }
}
