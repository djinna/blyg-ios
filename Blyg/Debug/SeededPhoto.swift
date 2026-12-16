#if DEBUG
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Photo data for the seeded pictures. The date is made up and the spot is a public pier.
enum SeededPhoto {
    private static let exif: [String: Any] = [
        kCGImagePropertyExifDateTimeOriginal as String: "2026:12:06 16:31:00",
        kCGImagePropertyExifOffsetTimeOriginal as String: "-08:00",
    ]

    static func dated(_ image: UIImage, index: Int) -> Data? {
        var properties: [String: Any] = [:]
        if index < 2 { properties[kCGImagePropertyExifDictionary as String] = exif }
        if index == 0 {
            properties[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 34.0083, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 118.4987, kCGImagePropertyGPSLongitudeRef as String: "W",
            ]
        }
        let data = NSMutableData()
        guard let picture = image.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, picture, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func taken() -> (UIImage, [String: Any]) {
        let size = CGSize(width: 4032, height: 3024)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.17, green: 0.29, blue: 0.43, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return (image, [kCGImagePropertyExifDictionary as String: exif])
    }
}
#endif
