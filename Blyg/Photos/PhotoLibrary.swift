import Photos
import UIKit

/// Adds photos taken in Blyglet to the library, with add-only access: Blyglet never reads it.
nonisolated enum PhotoLibrary {
    static let refusedNote = "Blyglet can't add to Photos. Allow Add Photos Only in Settings."

    /// False when the library refused.
    static func add(_ jpeg: Data, takenAt date: Date?, location: CLLocation?) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
                request.creationDate = date
                request.location = location
            }
            return true
        } catch {
            return false
        }
    }

    /// The stamped copy of a taken photo, at full size and with the original's date, so Photos puts the two side by side.
    /// Off the main actor: drawing a 24 MP picture takes about 100 MB and would stall the screen.
    @concurrent static func addStampedCopy(of original: Data, lines: [String], corner: StampCorner,
                                           takenAt date: Date?, location: CLLocation?) async -> Bool {
        guard let image = UIImage(data: original),
              let jpeg = PhotoStamp.draw(lines, in: corner, on: image).jpegData(compressionQuality: 0.92) else { return false }
        return await add(jpeg, takenAt: date, location: location)
    }
}
