import CoreLocation
import SwiftUI
import UIKit

/// A photo chosen for a post: what will be uploaded, and the picture shown while it's being described.
struct PickedPhoto: Identifiable {
    /// The longest side of the picture under the photo's controls.
    static let previewDimension: CGFloat = 1200

    enum Place: Equatable {
        case notLookedUp, looking
        case found(String)
        /// Why there's no name, in words for the person.
        case failed(String)
    }

    /// What a photo taken in Blyglet keeps for Photos.
    struct Taken {
        /// The full-size picture, as taken.
        let original: Data
        /// Nil while it's being saved.
        var originalSaved: Bool?
        /// Where the phone was when Place was turned on: the camera records no location.
        var location: CLLocation?
    }

    let id = UUID()
    /// The description as typed.
    var alt: String
    var size = PhotoSize.full
    let metadata: PhotoMetadata
    var taken: Taken?
    private(set) var stamp: PhotoStamp
    private(set) var place = Place.notLookedUp
    private(set) var preview = Image(decorative: "")
    private var jpeg = Data()
    /// Unstamped, so a change of corner or place redraws without reading the original again.
    private let resized: UIImage

    init(data: Data, alt: String = "", stamp: PhotoStamp = PhotoStamp()) throws {
        try self.init(resized: PhotoPrep.resized(from: data), metadata: PhotoMetadata.read(from: data), alt: alt, stamp: stamp)
    }

    /// A photo from the system camera: a picture, and its data beside it rather than inside.
    init(taken image: UIImage, properties: [String: Any], stamp: PhotoStamp = PhotoStamp()) throws {
        guard let original = image.jpegData(compressionQuality: 0.95) else { throw PhotoPrep.Failure.unreadable }
        try self.init(resized: PhotoPrep.fitted(image, within: PhotoPrep.maxDimension),
                      metadata: PhotoMetadata.read(properties: properties), alt: "", stamp: stamp)
        taken = Taken(original: original)
    }

    private init(resized: UIImage, metadata: PhotoMetadata, alt: String, stamp: PhotoStamp) throws {
        self.resized = resized
        self.metadata = metadata
        self.alt = alt
        self.stamp = stamp
        // Never the time of sharing: a photo that doesn't say when it was taken gets no stamp.
        if metadata.date == nil { self.stamp.isOn = false }
        self.stamp.showsPlace = false
        try redraw()
    }

    var upload: MediaUpload {
        MediaUpload(data: jpeg, filename: "photo.jpg", mimeType: "image/jpeg", alt: postedAlt, size: size)
    }

    var canStamp: Bool { metadata.date != nil }
    var canShowPlace: Bool { taken != nil || metadata.coordinate != nil }
    var isFindingPlace: Bool { stamp.isOn && stamp.showsPlace && place == .looking }

    var placeName: String? {
        if case .found(let name) = place, stamp.showsPlace { return name }
        return nil
    }

    /// The date line the switch shows, whether or not it's on.
    var dateLine: String? {
        guard let date = metadata.date else { return nil }
        let parts = PhotoStamp.dateAndTime(date, timeZone: metadata.timeZone)
        return "\(parts.date) · \(parts.time)"
    }

    /// What's drawn on the photo.
    var stampLines: [String] {
        guard stamp.isOn, let dateLine else { return [] }
        return [dateLine] + (placeName.map { [$0] } ?? [])
    }

    /// The sentence the description ends with, so the stamp's words reach screen readers.
    var stampSentence: String? {
        guard stamp.isOn, let date = metadata.date else { return nil }
        let parts = PhotoStamp.dateAndTime(date, timeZone: metadata.timeZone)
        let words = [parts.date, parts.time] + (placeName.map { [$0] } ?? [])
        return "Stamped \(words.joined(separator: ", "))."
    }

    private var postedAlt: String {
        guard let sentence = stampSentence else { return alt }
        let typed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = typed.last else { return sentence }
        return typed + (".!?…".contains(last) ? " " : ". ") + sentence
    }

    mutating func setStamp(_ on: Bool) {
        stamp.isOn = on && canStamp
        try? redraw()
    }

    mutating func setCorner(_ corner: StampCorner) {
        stamp.corner = corner
        try? redraw()
    }

    /// True when the name now needs looking up.
    mutating func setPlace(_ on: Bool) -> Bool {
        stamp.showsPlace = on && canShowPlace
        var needsLookup = false
        if stamp.showsPlace {
            switch place {
            case .notLookedUp, .failed:
                place = .looking
                needsLookup = true
            case .looking, .found: break
            }
        }
        try? redraw()
        return needsLookup
    }

    mutating func placeAnswered(_ answer: Place) {
        place = answer
        if case .failed = answer { stamp.showsPlace = false }
        try? redraw()
    }

    private mutating func redraw() throws {
        let lines = stampLines
        let full = lines.isEmpty ? resized : PhotoStamp.draw(lines, in: stamp.corner, on: resized)
        jpeg = try PhotoPrep.jpeg(full)
        preview = Image(uiImage: PhotoPrep.fitted(full, within: Self.previewDimension))
    }
}
