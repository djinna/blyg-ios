import CoreLocation

// The Watch app compiles Shared/Posting too, and posts no photos or videos.
#if os(iOS)

/// The date stamp of one photo or video: when and where it was taken, and what of that the person chose to show.
nonisolated struct DateStamp: Sendable {
    enum Place: Equatable {
        case notLookedUp, looking
        case found(String)
        /// Why there's no name, in words for the person.
        case failed(String)
    }

    let metadata: PhotoMetadata
    /// For a photo taken in Blyglet: the camera records no location, so Place asks where the phone is.
    let usesPhoneLocation: Bool
    /// The Place lookup under way. Cancel it when the photo or video is removed or its draft closed, so nothing more is asked.
    var lookup: Task<Void, Never>?
    private(set) var place = Place.notLookedUp
    /// Where the found name is.
    private(set) var location: CLLocation?
    private var choice: PhotoStamp

    init(metadata: PhotoMetadata, choice: PhotoStamp = PhotoStamp(), usesPhoneLocation: Bool = false) {
        self.metadata = metadata
        self.usesPhoneLocation = usesPhoneLocation
        self.choice = choice
        // Never the time of sharing: a photo or video that doesn't say when it was taken gets no stamp.
        if metadata.date == nil { self.choice.isOn = false }
        self.choice.showsPlace = false
    }

    var isOn: Bool { choice.isOn }
    var corner: StampCorner { choice.corner }
    var showsPlace: Bool { choice.showsPlace }
    var isPossible: Bool { metadata.date != nil }
    var canShowPlace: Bool { usesPhoneLocation || metadata.coordinate != nil }
    var isFindingPlace: Bool { isOn && showsPlace && place == .looking }

    var placeName: String? {
        if case .found(let name) = place, showsPlace { return name }
        return nil
    }

    /// The date line the switch shows, whether or not it's on.
    var dateLine: String? {
        guard let date = metadata.date else { return nil }
        let parts = PhotoStamp.dateAndTime(date, timeZone: metadata.timeZone)
        return "\(parts.date) · \(parts.time)"
    }

    /// What's drawn on the picture; nil for no stamp.
    var drawing: StampDrawing? {
        guard isOn, let dateLine else { return nil }
        return StampDrawing(lines: [dateLine] + (placeName.map { [$0] } ?? []), corner: corner)
    }

    /// The sentence the description ends with, so the stamp's words reach screen readers.
    var sentence: String? {
        guard isOn, let date = metadata.date else { return nil }
        let parts = PhotoStamp.dateAndTime(date, timeZone: metadata.timeZone)
        let words = [parts.date, parts.time] + (placeName.map { [$0] } ?? [])
        return "Stamped \(words.joined(separator: ", "))."
    }

    /// The description as posted: what was typed, then the stamp's words.
    func description(typed alt: String) -> String {
        guard let sentence else { return alt }
        let typed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = typed.last else { return sentence }
        return typed + (".!?…".contains(last) ? " " : ". ") + sentence
    }

    mutating func setOn(_ on: Bool) {
        choice.isOn = on && isPossible
        if !isOn { withdrawLookup() }
    }

    mutating func setCorner(_ corner: StampCorner) { choice.corner = corner }

    /// True when the name now needs looking up.
    mutating func setPlace(_ on: Bool) -> Bool {
        choice.showsPlace = on && canShowPlace
        guard showsPlace else { withdrawLookup(); return false }
        switch place {
        case .notLookedUp, .failed:
            place = .looking
            return true
        case .looking, .found: return false
        }
    }

    mutating func placeAnswered(_ answer: Place, at location: CLLocation? = nil) {
        place = answer
        self.location = location
        if case .failed = answer { choice.showsPlace = false }
    }

    /// A lookup not yet answered is dropped with its opt-in; a name already found is kept.
    mutating func withdrawLookup() {
        lookup?.cancel()
        lookup = nil
        if place == .looking {
            place = .notLookedUp
            choice.showsPlace = false
        }
    }

    /// For a stamp that couldn't be drawn.
    mutating func drop() {
        choice.isOn = false
        choice.showsPlace = false
    }
}
#endif
