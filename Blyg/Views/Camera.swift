import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The system camera, for one photo.
struct CameraPicker: UIViewControllerRepresentable {
    /// The photo and what the camera recorded about it.
    let onTake: (UIImage, [String: Any]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onTake(image, info[.mediaMetadata] as? [String: Any] ?? [:])
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// A camera shot as a photo file, so it goes where a picked one does.
nonisolated enum CameraPhoto {
    /// The shot's file, which is what Photos keeps and what the post's picture is made from. Off the main thread: a
    /// full-size shot is slow to encode, and the camera can't close while the main thread does it.
    @concurrent static func prepare(_ image: UIImage, metadata: [String: Any]) async -> Data? {
        data(from: image, metadata: metadata)
    }

    /// A full-size JPEG that keeps what the camera recorded, the date taken above all, and carries no location.
    /// The camera hands over pixels and metadata apart, so the file has to be put together here.
    static func data(from image: UIImage, metadata: [String: Any], now: Date = .now) -> Data? {
        guard let pixels = image.cgImage else { return nil }
        var properties = metadata
        properties[kCGImagePropertyGPSDictionary as String] = nil

        var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        // The moment of capture stands in only when the camera recorded no date at all, so a recorded
        // digitized or TIFF date still wins, in the order PhotoMetadata reads them.
        if exif[kCGImagePropertyExifDateTimeOriginal as String] == nil,
           exif[kCGImagePropertyExifDateTimeDigitized as String] == nil,
           tiff?[kCGImagePropertyTIFFDateTime as String] == nil {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy:MM:dd HH:mm:ss" // EXIF's own form, in local time
            exif[kCGImagePropertyExifDateTimeOriginal as String] = format.string(from: now)
            properties[kCGImagePropertyExifDictionary as String] = exif
        }

        // The pixels are the sensor's; the image's orientation says which way up they go.
        let orientation = orientation(image.imageOrientation).rawValue
        properties[kCGImagePropertyOrientation as String] = orientation
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = orientation
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        properties[kCGImageDestinationLossyCompressionQuality as String] = 0.95

        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, pixels, properties as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    private static func orientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
