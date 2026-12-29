import SwiftUI
import UIKit

/// How adding a picture to Photos went.
nonisolated enum PhotoSave: String, Sendable { case saved, refused, failed }

/// A photo chosen for a post: what will be uploaded, and the picture shown while it's being described.
nonisolated struct PickedPhoto: Identifiable, Sendable {
    /// The longest side of the picture under the photo's controls.
    static let previewDimension: CGFloat = 1200

    /// What a photo taken in Blyglet keeps for Photos.
    struct Taken {
        /// The full-size picture, as taken.
        let original: Data
        /// Nil while it's being saved.
        var originalSaved: PhotoSave?
    }

    let id = UUID()
    /// The description as typed.
    var alt: String
    var size = PhotoSize.full
    var taken: Taken?
    /// A seam for the tests: a real photo at upload size always encodes.
    var encode: @Sendable (UIImage) throws -> Data = PhotoPrep.jpeg
    private(set) var stamp: DateStamp
    private(set) var preview = Image(decorative: "")
    private var jpeg = Data()
    /// The stamp the picture and bytes were last drawn with.
    private var drawn: StampDrawing?
    /// Unstamped, so a change of corner or place redraws without reading the original again.
    private let resized: UIImage

    init(data: Data, alt: String = "", stamp: PhotoStamp = PhotoStamp()) throws {
        try self.init(resized: PhotoPrep.resized(from: data), alt: alt, stamp: DateStamp(metadata: .read(from: data), choice: stamp))
    }

    /// A photo from the camera, as the file `CameraPhoto` made, which Photos keeps whole beside the stamped copy.
    init(takenFile data: Data, stamp: PhotoStamp = PhotoStamp()) throws {
        try self.init(resized: PhotoPrep.resized(from: data), alt: "",
                      stamp: DateStamp(metadata: .read(from: data), choice: stamp, usesPhoneLocation: true))
        taken = Taken(original: data)
    }

    /// The same photos made off the main actor: decoding, resizing and drawing a full-size shot takes long enough to stall the screen.
    @concurrent static func made(from data: Data, stamp: PhotoStamp) async throws -> sending PickedPhoto {
        try PickedPhoto(data: data, stamp: stamp)
    }

    @concurrent static func made(fromTakenFile data: Data, stamp: PhotoStamp) async throws -> sending PickedPhoto {
        try PickedPhoto(takenFile: data, stamp: stamp)
    }

    private init(resized: UIImage, alt: String, stamp: DateStamp) throws {
        self.resized = resized
        self.alt = alt
        self.stamp = stamp
        try redraw()
    }

    var upload: MediaUpload {
        MediaUpload(data: jpeg, filename: "photo.jpg", mimeType: "image/jpeg", alt: stamp.description(typed: alt), size: size)
    }

    /// False when not even the unstamped picture would encode: there's nothing to send.
    var isPrepared: Bool { !jpeg.isEmpty }
    var blocksPosting: Bool { stamp.isFindingPlace || !isPrepared }

    mutating func restamp(_ change: (inout DateStamp) -> Void) {
        change(&stamp)
        redrawOrDropStamp()
    }

    /// A change that can't be drawn turns the stamp off, so an earlier stamp's picture is never posted.
    private mutating func redrawOrDropStamp() {
        do {
            try redraw()
        } catch {
            stamp.drop()
            do { try redraw() } catch {
                jpeg = Data()
                drawn = nil
            }
        }
    }

    private mutating func redraw() throws {
        let next = stamp.drawing
        guard jpeg.isEmpty || next != drawn else { return }
        let full = next?.draw(on: resized) ?? resized
        jpeg = try encode(full)
        drawn = next
        preview = Image(uiImage: PhotoPrep.fitted(full, within: Self.previewDimension))
    }
}
