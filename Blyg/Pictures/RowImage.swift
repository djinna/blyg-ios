import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A picture as the feed's rows draw it: as many pixels wide as the row, upright, and only as much of its height as a row
/// can show. A 12 MP photo takes 47 MB drawn from the original, and 3.4 MB this way.
nonisolated struct RowImage: Sendable {
    var image: UIImage
    /// The row width it was made for, in pixels.
    var width: Int
    /// The original has no more pixels across than this, so no wider row could be sharper.
    var isWhole: Bool
    /// Nothing in it is see-through, so it can be saved as a JPEG.
    var isOpaque: Bool
    var freshness: PictureFreshness

    func fills(_ width: Int) -> Bool { isWhole || self.width >= width }

    /// The memory it takes, in bytes.
    var cost: Int { image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0 }

    /// The most pixels an original may have, so that a hostile one can't use up the phone's memory. ImageIO reads a JPEG a
    /// strip at a time, but an interlaced PNG only whole: 48 MP of that takes 200 MB while it's read. Phones take 48 MP HEICs
    /// and 108 MP JPEGs.
    static func mostPixels(_ type: String?) -> Double { type == UTType.jpeg.identifier ? 120e6 : 50e6 }

    /// The most pixels to make before the top is taken: 48 MB.
    private static let mostMade = 12e6

    /// A row shows the top 180 points at most. Kept to three quarters of the width, a picture fills any row of 240 points or
    /// more as the whole of it would, also when the phone is turned or unfolded to a narrower one.
    static let tallest = 0.75

    /// Made with ImageIO, which reads a large JPEG at about the size asked for instead of unpacking all of it. Nil for what
    /// isn't a picture here, SVG included (`AsyncImage` doesn't show one either).
    init?(data: Data, width: Int, freshness: PictureFreshness) {
        guard width > 0, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source) // the first frame of an animated one
        guard let about = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let across = about[kCGImagePropertyPixelWidth] as? Double, let down = about[kCGImagePropertyPixelHeight] as? Double,
              across >= 1, down >= 1, across * down <= Self.mostPixels(CGImageSourceGetType(source) as String?) else { return nil }
        let orientation = about[kCGImagePropertyOrientation] as? Int ?? 1
        let upright = orientation >= 5 ? CGSize(width: down, height: across) : CGSize(width: across, height: down)
        let scale = min(1, Double(width) / upright.width)
        let height = upright.height * scale
        let made: CGImage?
        if orientation == 1, upright.width * scale * height > Self.mostMade {
            // Very tall, as a screenshot of a whole page: its top alone, straight from the original.
            made = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCache: false] as CFDictionary)
                .flatMap { Self.top(of: $0, width: Int((upright.width * scale).rounded())) }
        } else {
            let fit = min(1, (Self.mostMade / (upright.width * scale * height)).squareRoot())
            let small = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: (max(upright.width, upright.height) * scale * fit).rounded(.up),
            ] as CFDictionary)
            made = small.flatMap { Double($0.height) > (Double($0.width) * Self.tallest).rounded(.up) ? Self.top(of: $0, width: $0.width) : $0 }
        }
        guard let made else { return nil }
        image = UIImage(cgImage: made)
        self.width = width
        isWhole = scale == 1
        isOpaque = about[kCGImagePropertyHasAlpha] as? Bool != true
        self.freshness = freshness
    }

    /// The top of a tall picture in pixels of its own: a plain crop would hold on to all of the original's.
    private static func top(of image: CGImage, width: Int) -> CGImage? {
        let shown = min(image.height, Int((Double(image.width) * tallest).rounded(.up)))
        let height = Int((Double(shown) * Double(width) / Double(image.width)).rounded(.up))
        guard width > 0, height > 0, let part = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: shown)) else { return nil }
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                                          | (isOpaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// As a file: JPEG, or PNG when it has see-through parts.
    var encoded: Data? {
        guard let picture = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, (isOpaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

/// How long a picture is taken as the newest at its address, and what to ask the server with after that.
nonisolated struct PictureFreshness: Codable, Sendable, Equatable {
    var until: Date
    var etag: String?
    var lastModified: String?

    /// The server's own word (`max-age`), but asked again no sooner than after an hour and no later than after 30 days. A day
    /// where it says nothing.
    /// `before`: what was known, for a server that says "not changed" without repeating it.
    init(_ answer: FetchResult, now: Date, after before: PictureFreshness? = nil) {
        let said = Self.directives(answer.cacheControl)
        let seconds = if said["no-cache"] != nil || said["no-store"] != nil { 0.0 } else { said["max-age"].map { Double($0) ?? 0 } ?? 86_400 }
        until = now.addingTimeInterval(min(max(seconds, 3_600), 30 * 86_400))
        etag = answer.etag ?? before?.etag
        lastModified = answer.lastModified ?? before?.lastModified
    }

    /// The server asks for its answer not to be saved at all.
    static func forbidsSaving(_ answer: FetchResult) -> Bool { directives(answer.cacheControl)["no-store"] != nil }

    /// Asks for the picture only if it has changed.
    var questions: [String: String] {
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        if let lastModified { headers["If-Modified-Since"] = lastModified }
        return headers
    }

    private static func directives(_ header: String?) -> [String: String] {
        var found: [String: String] = [:]
        for part in (header ?? "").lowercased().split(separator: ",") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"")) }
            if let name = pair.first { found[name] = pair.count > 1 ? pair[1] : "" }
        }
        return found
    }
}
