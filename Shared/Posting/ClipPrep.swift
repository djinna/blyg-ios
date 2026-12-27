import AVFoundation
import UIKit

// The Watch app compiles Shared/Posting too, and posts no clips.
#if os(iOS)

/// A picked clip as it came, and what deciding its size needs.
nonisolated struct ClipSource: Sendable {
    let file: TemporaryFile
    let seconds: Double
    let hasSound: Bool
    /// A frame from a little way in, as a JPEG Studio takes beside the clip.
    let poster: Data?
}

/// A clip ready to upload.
nonisolated struct PreparedClip: Sendable, Equatable {
    let file: TemporaryFile
    let seconds: Double
    /// The short side of the finished picture, not of the size asked for: an export never enlarges.
    let lines: Int

    /// "0:14 · 720p"
    var label: String {
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d · %dp", whole / 60, whole % 60, lines)
    }
}

/// Turns a picked clip into one Studio takes: an H.264 MP4 within the blyg's limit, without its location.
///
/// Apple's exporter lowers the quality to meet `fileLengthLimit`, but treats it as a target and doesn't count the sound.
/// So the sound is allowed for, the finished file is measured, and one that's over goes down a size. Measured on an
/// iPhone 18 Pro Max (iOS 27.2.1, 2026-12-27): clips of 8 to 60 s all fitted 7 MB on the first try, in under 5 s each.
nonisolated enum ClipPrep {
    enum Failure: Error, Equatable {
        case unreadable
        /// About this many seconds would fit.
        case tooLong(fits: Double)
        /// The export kept something that says where the clip was filmed.
        case keptLocation
    }

    struct Size: Sendable, Equatable {
        let preset: String
        /// The least video bits a second this size looks better with than the next one down.
        let floor: Double
    }

    static let sizes = [Size(preset: AVAssetExportPreset1280x720, floor: 3_300_000),
                        Size(preset: AVAssetExportPreset960x540, floor: 1_900_000),
                        Size(preset: AVAssetExportPreset640x480, floor: smallestRate)]
    /// Only for a clip the sizes above overshot.
    static let lastResort = AVAssetExportPresetMediumQuality
    static let smallestRate = 690_000.0
    static let soundRate = 200_000.0
    /// The share of the limit aimed for: finished files land within about 1% of what's asked.
    static let margin = 0.95
    /// Studio's own limit for a poster (`POSTER_MAX_BYTES`, 0.82.0 and later).
    static let maxPosterBytes = 256 * 1024

    /// The largest size whose quality holds up at this length, or nil when the clip is too long for any.
    static func size(seconds: Double, maxBytes: Int, hasSound: Bool) -> Size? {
        let rate = Double(maxBytes) * margin * 8 / seconds - (hasSound ? soundRate : 0)
        return sizes.first { rate >= $0.floor }
    }

    /// The longest clip that fits, in seconds.
    static func longest(maxBytes: Int, hasSound: Bool) -> Double {
        Double(maxBytes) * margin * 8 / (smallestRate + (hasSound ? soundRate : 0))
    }

    @concurrent static func inspect(_ file: TemporaryFile) async throws -> ClipSource {
        let asset = AVURLAsset(url: file.url)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0,
              let video = try? await asset.loadTracks(withMediaType: .video), !video.isEmpty else { throw Failure.unreadable }
        let sound = try await asset.loadTracks(withMediaType: .audio)
        return ClipSource(file: file, seconds: seconds, hasSound: !sound.isEmpty, poster: await poster(of: file.url, seconds: seconds))
    }

    /// Phone clips often open on a hand or a blur, so the frame comes from a second in, or halfway through a short one.
    private static func poster(of url: URL, seconds: Double) async -> Data? {
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 1280, height: 1280)
        guard let frame = try? await frames.image(at: CMTime(seconds: min(1, seconds / 2), preferredTimescale: 600)).image else { return nil }
        for quality in [0.7, 0.5, 0.3] {
            if let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: quality), jpeg.count <= maxPosterBytes { return jpeg }
        }
        return nil
    }

    /// Cancelling the task that runs this stops the export.
    @concurrent static func convert(_ source: ClipSource, maxBytes: Int, removingSound: Bool) async throws -> PreparedClip {
        let hasSound = source.hasSound && !removingSound
        guard let first = size(seconds: source.seconds, maxBytes: maxBytes, hasSound: hasSound) else {
            throw Failure.tooLong(fits: longest(maxBytes: maxBytes, hasSound: hasSound))
        }
        let original = AVURLAsset(url: source.file.url)
        let asset = try await pictureAndSound(of: original, sound: hasSound)
        // A composition doesn't keep the asset it reads from, and in the app its export fails (-12780) once that's gone.
        defer { withExtendedLifetime(original) {} }
        let target = Double(maxBytes) * margin - (hasSound ? soundRate * source.seconds / 8 : 0)
        for preset in sizes.drop(while: { $0 != first }).map(\.preset) + [lastResort] {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.unreadable }
            session.shouldOptimizeForNetworkUse = true // the index goes first, so it plays before it's all downloaded
            session.metadataItemFilter = .forSharing() // drops the location; clearing `metadata` alone keeps it
            session.fileLengthLimit = Int64(target)
            let made = TemporaryFile(extension: "mp4")
            try await session.export(to: made.url, as: .mp4)
            try Task.checkCancellation()
            guard made.byteCount <= maxBytes else { continue }
            let result = AVURLAsset(url: made.url)
            guard try await !saysWhere(result) else { throw Failure.keptLocation }
            guard let track = try await result.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
            let size = try await track.load(.naturalSize)
            return PreparedClip(file: made, seconds: source.seconds, lines: Int(min(size.width, size.height)))
        }
        throw Failure.tooLong(fits: longest(maxBytes: maxBytes, hasSound: hasSound) * 0.8)
    }

    /// Only the picture and, if it's kept, the sound reach the export. A camera's clip also has tracks of timed notes (which
    /// way up the phone was, and others); the exporter keeps those, and any of them could say where it was filmed.
    private static func pictureAndSound(of original: AVURLAsset, sound: Bool) async throws -> AVAsset {
        guard let track = try await original.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let composition = AVMutableComposition()
        guard let copy = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.unreadable }
        let (range, transform) = try await track.load(.timeRange, .preferredTransform)
        try copy.insertTimeRange(range, of: track, at: .zero)
        copy.preferredTransform = transform
        guard sound else { return composition }
        // An iPhone can record the same sound twice, in stereo and as spatial audio; the one that plays by default is enabled.
        let tracks = try await original.loadTracks(withMediaType: .audio)
        var heard = tracks.first
        for one in tracks where try await one.load(.isEnabled) { heard = one; break }
        guard let heard, let copy = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.unreadable }
        // As far into the picture as it was, so the two stay together.
        let shared = try await heard.load(.timeRange).intersection(range)
        if !shared.isEmpty { try copy.insertTimeRange(shared, of: heard, at: shared.start - range.start) }
        return composition
    }

    /// Whether a file still says where it was filmed. Asked of every finished clip, because a post is public: an export
    /// that kept the location is refused, never uploaded.
    static func saysWhere(_ asset: AVAsset) async throws -> Bool {
        let places: Set<AVMetadataIdentifier> = [.commonIdentifierLocation, .quickTimeMetadataLocationISO6709, .quickTimeUserDataLocationISO6709,
                                                 .identifier3GPUserDataLocation, .quickTimeMetadataLocationName, .quickTimeMetadataLocationBody,
                                                 .quickTimeMetadataLocationNote, .quickTimeMetadataLocationRole, .quickTimeMetadataLocationDate]
        func hasPlace(_ items: [AVMetadataItem]) -> Bool {
            items.contains { $0.identifier.map(places.contains) == true || $0.commonKey == .commonKeyLocation }
        }
        for format in try await asset.load(.availableMetadataFormats) where hasPlace(try await asset.loadMetadata(for: format)) { return true }
        for track in try await asset.load(.tracks) {
            // A track of timed notes can carry a place at any moment, so none may be left.
            if track.mediaType == .metadata { return true }
            for format in try await track.load(.availableMetadataFormats) where hasPlace(try await track.loadMetadata(for: format)) { return true }
        }
        return false
    }
}
#endif
