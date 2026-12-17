import Photos
import UIKit

/// Adds photos taken in Blyglet to the library, with add-only access: Blyglet never reads it.
nonisolated enum PhotoLibrary {
    static let refusedNote = "Blyglet can't add to Photos. Allow Add Photos Only in Settings."

    /// Under a taken photo whose original wasn't saved; a saved one needs no note.
    static let originalRefusedNote = "Not saved to Photos, but still in this post. To keep copies, allow Blyglet to add photos in Settings."
    static let originalFailedNote = "Couldn't save a copy to Photos. The photo is still in this post."
    static let copyFailedNote = "Blyglet couldn't save the stamped copy to Photos."

    static func add(_ jpeg: Data, takenAt date: Date?, location: CLLocation?) async -> PhotoSave {
        #if DEBUG
        if let stubbed = LaunchFlags.value(after: LaunchFlags.stubPhotoCopy).flatMap(PhotoSave.init(rawValue:)) { return stubbed }
        #endif
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .refused }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
                request.creationDate = date
                request.location = location
            }
            return .saved
        } catch {
            return .failed
        }
    }

    /// The stamped copy of a taken photo, at full size and with the original's date, so Photos puts the two side by side.
    /// Off the main actor: drawing a 24 MP picture takes about 100 MB and would stall the screen.
    @concurrent static func addStampedCopy(of original: Data, lines: [String], corner: StampCorner,
                                           takenAt date: Date?, location: CLLocation?) async -> PhotoSave {
        guard let image = UIImage(data: original),
              let jpeg = PhotoStamp.draw(lines, in: corner, on: image).jpegData(compressionQuality: 0.92) else { return .failed }
        return await add(jpeg, takenAt: date, location: location)
    }
}
