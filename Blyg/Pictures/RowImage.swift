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
    /// Nothing in it is see-through, so it can be packed as a JPEG.
    var isOpaque: Bool
    var freshness: PictureFreshness

    func fills(_ width: Int) -> Bool { isWhole || self.width >= width }

    /// The memory it takes, in bytes.
    var cost: Int { image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0 }

    /// The most pixels an original may have, so that a hostile one can't use up the phone's memory. Phones take 108 MP photos.
    static let mostPixels = 120e6

    /// The most pixels to make before the top is taken: 48 MB.
    private static let mostMade = 12e6

    /// A row shows the top 180 points at most. Kept to three quarters of the width, a picture fills any row of 240 points or
    /// more as the whole of it would, also when the phone is turned or unfolded to a narrower one.
    static let tallest = 0.75

}

nonisolated extension RowImage {
    /// Made with ImageIO, which reads a large JPEG at about the size asked for instead of unpacking all of it. Nil for what
    /// isn't a picture here, SVG included (`AsyncImage` doesn't show one either).
    init?(data: Data, width: Int, freshness: PictureFreshness) {
        guard width > 0, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source) // the first frame of an animated one
        guard let about = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let across = about[kCGImagePropertyPixelWidth] as? Double, let down = about[kCGImagePropertyPixelHeight] as? Double,
              across >= 1, down >= 1, across * down <= Self.mostPixels else { return nil }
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
}

/// A row's picture packed as a file is, but kept in memory: about a twentieth of the room.
nonisolated struct PackedRowImage: Sendable {
    let data: Data
    let width: Int
    let isWhole: Bool
    let isOpaque: Bool
    var freshness: PictureFreshness

    /// As a JPEG, or a PNG when it has see-through parts.
    init?(_ picture: RowImage) {
        guard let image = picture.image.cgImage else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, (picture.isOpaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { return nil }
        self.data = data as Data
        width = picture.width
        isWhole = picture.isWhole
        isOpaque = picture.isOpaque
        freshness = picture.freshness
    }

    @concurrent func unpacked() async -> RowImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return RowImage(image: UIImage(cgImage: image), width: width, isWhole: isWhole, isOpaque: isOpaque, freshness: freshness)
    }
}

/// How long a kept picture is shown without asking the server for a newer one, and what to ask with after that.
nonisolated struct PictureFreshness: Sendable, Equatable {
    var until: Date
    var etag: String?
    var lastModified: String?

    /// As long as the server says (`max-age`), an hour at most. Where it says nothing, it's asked each time the row comes back,
    /// as `AsyncImage` asks.
    /// `before`: what was known, for a server that says "not changed" without repeating it.
    init(_ answer: FetchResult, now: Date, after before: PictureFreshness? = nil) {
        let said = (answer.cacheControl ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let mayStay = !said.contains { $0.hasPrefix("no-cache") || $0.hasPrefix("no-store") }
        let age = said.first { $0.hasPrefix("max-age=") }.flatMap { Double($0.dropFirst(8)) } ?? 0
        until = now.addingTimeInterval(mayStay ? min(max(age, 0), 3_600) : 0)
        etag = answer.etag ?? before?.etag
        lastModified = answer.lastModified ?? before?.lastModified
    }

    /// Asks for the picture only if it has changed.
    var questions: [String: String] {
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        if let lastModified { headers["If-Modified-Since"] = lastModified }
        return headers
    }
}
