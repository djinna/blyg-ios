import SwiftUI
import UIKit

/// A photo chosen for a post: what will be uploaded, and the picture shown while it's being described.
struct PickedPhoto: Identifiable {
    let id = UUID()
    var upload: MediaUpload
    let preview: Image

    init(data: Data, alt: String = "") throws {
        try self.init(upload: PhotoPrep.upload(from: data, alt: alt))
    }

    /// For a caller that has already made the upload off the main thread.
    init(upload: MediaUpload) throws {
        guard let image = UIImage(data: upload.data) else { throw PhotoPrep.Failure.unreadable }
        self.upload = upload
        preview = Image(uiImage: image)
    }
}
