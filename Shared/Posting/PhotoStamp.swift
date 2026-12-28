import UIKit

nonisolated enum StampCorner: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    var label: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }

    var symbol: String {
        switch self {
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        }
    }

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
}

/// One photo's or video's stamp settings.
nonisolated struct PhotoStamp: Sendable, Equatable {
    var isOn = false
    var corner = StampCorner.bottomRight
    var showsPlace = false

    /// The corner and the switch carry over to the next photo or video; Place never does, so no place shows unasked.
    /// The app and the share sheet each remember their own, like `PostTarget.lastUsed` (privacy manifest: CA92.1).
    static var remembered: PhotoStamp {
        get {
            let defaults = UserDefaults.standard
            return PhotoStamp(isOn: defaults.bool(forKey: onKey),
                              corner: defaults.string(forKey: cornerKey).flatMap(StampCorner.init) ?? .bottomRight)
        }
        set {
            UserDefaults.standard.set(newValue.isOn, forKey: onKey)
            UserDefaults.standard.set(newValue.corner.rawValue, forKey: cornerKey)
        }
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: onKey)
        UserDefaults.standard.removeObject(forKey: cornerKey)
    }

    private static let onKey = "stampOn"
    private static let cornerKey = "stampCorner"

    /// "Dec 6, 2026" and the time as the phone writes them, 12- or 24-hour included.
    static func dateAndTime(_ date: Date, timeZone: TimeZone?, locale: Locale = .autoupdatingCurrent) -> (date: String, time: String) {
        let zone = timeZone ?? .current
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: zone)
        let clock = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)
        return (date.formatted(day), date.formatted(clock))
    }

    /// The stamped picture, at the pixel size of `image`. The preview and the upload both come from here.
    /// Text is 4.5% of the short side, 5% of the width and of the height in from the edges (the graphics-safe
    /// margin of EBU R 95 and SMPTE ST 2046-1); a line too long for that space shrinks the text to fit.
    static func draw(_ lines: [String], in corner: StampCorner, on image: UIImage) -> UIImage {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            drawWords(lines, in: corner, size: size)
        }
    }

    /// The words alone on a clear picture this size, to lay over each frame of a video.
    static func words(_ lines: [String], in corner: StampCorner, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in drawWords(lines, in: corner, size: size) }
    }

    private static func drawWords(_ lines: [String], in corner: StampCorner, size: CGSize) {
        guard !lines.isEmpty else { return }
        let inset = CGSize(width: size.width * 0.05, height: size.height * 0.05)
        var points = min(size.width, size.height) * 0.045
        func font() -> UIFont { .monospacedDigitSystemFont(ofSize: points, weight: .semibold) }
        func widest() -> CGFloat { lines.map { ($0 as NSString).size(withAttributes: [.font: font()]).width }.max() ?? 0 }
        // Measured again after each step: the system font spaces small text wider, so width doesn't scale with size.
        let room = size.width - 2 * inset.width
        while widest() > room, points > 1 { points *= min(0.98, room / widest()) }

        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = points * 0.15
        shadow.shadowOffset = CGSize(width: 0, height: points * 0.05)
        let attributes: [NSAttributedString.Key: Any] = [.font: font(), .foregroundColor: UIColor.white, .shadow: shadow]
        let lineHeight = font().lineHeight
        let top = corner.isTop ? inset.height : size.height - inset.height - lineHeight * CGFloat(lines.count)
        for (index, line) in lines.enumerated() {
            let width = (line as NSString).size(withAttributes: attributes).width
            let x = corner.isLeft ? inset.width : size.width - inset.width - width
            (line as NSString).draw(at: CGPoint(x: x, y: top + lineHeight * CGFloat(index)), withAttributes: attributes)
        }
    }
}

/// What a stamp puts on a picture. The same drawing made twice is the same stamp, so nothing needs drawing again.
nonisolated struct StampDrawing: Sendable, Equatable {
    let lines: [String]
    let corner: StampCorner

    func draw(on image: UIImage) -> UIImage { PhotoStamp.draw(lines, in: corner, on: image) }
    func words(size: CGSize) -> UIImage { PhotoStamp.words(lines, in: corner, size: size) }
}
