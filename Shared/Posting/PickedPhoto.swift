import SwiftUI
import UIKit

/// A photo chosen for a post: what will be uploaded, and the picture shown while it's being described.
struct PickedPhoto: Identifiable {
    let id = UUID()
    var upload: MediaUpload
    let preview: Image

    init(data: Data, alt: String = "") throws {
        let upload = try PhotoPrep.upload(from: data, alt: alt)
        guard let image = UIImage(data: upload.data) else { throw PhotoPrep.Failure.unreadable }
        self.upload = upload
        preview = Image(uiImage: image)
    }
}
