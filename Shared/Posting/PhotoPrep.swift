import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Turns a picked photo into an upload Studio accepts: JPEG, at most 2048 px on the long side,
/// well under Studio's 5 MiB limit. Re-encoding also drops the photo's location and camera metadata.
nonisolated enum PhotoPrep {
    static let maxDimension: CGFloat = 2048
    static let maxBytes = 5 * 1024 * 1024

    enum Failure: Error { case unreadable, tooLarge }

    /// The upright picture at upload size.
    static func resized(from data: Data) throws -> UIImage {
        // UIKit only reads the size here; the picture is unpacked when it's drawn.
        // The pool lets go of the unpacked picture before the next photo; otherwise that waits for the run loop.
        try autoreleasepool {
            guard let image = UIImage(data: data) else { throw Failure.unreadable }
            return drawn(halved(image, from: data) ?? image, size: size(of: image, within: maxDimension))
        }
    }

    static func fitted(_ image: UIImage, within side: CGFloat) -> UIImage {
        drawn(image, size: size(of: image, within: side))
    }

    /// A large HEIC photo unpacked at a half (or quarter) of its size, so the whole picture is never in memory: at 48 MP
    /// that took 400 MB, and iOS ends the Share extension at about 120. UIKit already does this for a JPEG.
    /// Only whole halves that are still at least upload size: ImageIO's own scaling to an exact size moves detail by up to
    /// half a pixel and can come out a pixel short. Nil when there's nothing to halve.
    static func halved(_ image: UIImage, from data: Data) -> UIImage? {
        var side = max(image.size.width, image.size.height)
        guard side / 2 >= maxDimension,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.heic.identifier else { return nil }
        while side / 2 >= maxDimension { side /= 2 }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, // never the small one a camera puts in the file
            kCGImageSourceThumbnailMaxPixelSize: side.rounded(.up),
            kCGImageSourceShouldCache: false,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
            .map { UIImage(cgImage: $0, scale: 1, orientation: image.imageOrientation) }
    }

    private static func size(of image: UIImage, within side: CGFloat) -> CGSize {
        let scale = min(1, side / max(image.size.width, image.size.height))
        return CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    }

    private static func drawn(_ image: UIImage, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func jpeg(_ image: UIImage) throws -> Data {
        for quality in [0.85, 0.7, 0.5] {
            if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= maxBytes { return jpeg }
        }
        throw Failure.tooLarge
    }
}
