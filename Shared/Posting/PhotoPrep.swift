import UIKit

/// Turns a picked photo into an upload Studio accepts: JPEG, at most 2048 px on the long side,
/// well under Studio's 5 MiB limit. Re-encoding also drops the photo's location and camera metadata.
nonisolated enum PhotoPrep {
    static let maxDimension: CGFloat = 2048
    static let maxBytes = 5 * 1024 * 1024

    enum Failure: Error { case unreadable, tooLarge }

    /// The upright picture at upload size.
    static func resized(from data: Data) throws -> UIImage {
        guard let image = UIImage(data: data) else { throw Failure.unreadable }
        return fitted(image, within: maxDimension)
    }

    static func fitted(_ image: UIImage, within side: CGFloat) -> UIImage {
        let scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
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
