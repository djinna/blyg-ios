import AVFoundation
import UIKit

// The Watch app compiles Shared/Posting too, and posts no clips.
#if os(iOS)
import VideoToolbox

/// A picked clip as it came, and what deciding its size needs.
nonisolated struct ClipSource: Sendable {
    let file: TemporaryFile
    let seconds: Double
    let hasSound: Bool
    /// When and where it was filmed. The conversion drops both, so they're read first, for the date stamp.
    let metadata: PhotoMetadata
    /// A frame from a little way in, without a stamp.
    let still: UIImage?
}

/// A clip ready to upload.
nonisolated struct PreparedClip: Sendable, Equatable {
    let file: TemporaryFile
    let seconds: Double
    /// The short side of the finished picture, not of the size asked for: an export never enlarges.
    let lines: Int
    /// The size it was made at, which can be smaller than its length alone would give.
    var size: ClipPrep.Size?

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
        /// What the preset fits the picture in, whichever way up it is.
        let long, short: Double
    }

    static let sizes = [Size(preset: AVAssetExportPreset1280x720, floor: 3_300_000, long: 1280, short: 720),
                        Size(preset: AVAssetExportPreset960x540, floor: 1_900_000, long: 960, short: 540),
                        Size(preset: AVAssetExportPreset640x480, floor: smallestRate, long: 640, short: 480)]
    /// Only for a clip the sizes above overshot.
    static let lastResort = Size(preset: AVAssetExportPresetMediumQuality, floor: 0, long: 640, short: 480)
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
        return ClipSource(file: file, seconds: seconds, hasSound: !sound.isEmpty, metadata: await .read(from: asset),
                          still: await still(of: file.url, seconds: seconds))
    }

    /// Phone clips often open on a hand or a blur, so the frame comes from a second in, or halfway through a short one.
    private static func still(of url: URL, seconds: Double) async -> UIImage? {
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 1280, height: 1280)
        return try? await UIImage(cgImage: frames.image(at: CMTime(seconds: min(1, seconds / 2), preferredTimescale: 600)).image)
    }

    /// A still as a JPEG Studio takes beside the clip.
    static func poster(_ still: UIImage) -> Data? {
        for quality in [0.7, 0.5, 0.3] {
            if let jpeg = still.jpegData(compressionQuality: quality), jpeg.count <= maxPosterBytes { return jpeg }
        }
        return nil
    }

    /// Cancelling the task that runs this stops the export. `sounding` is this clip already made with its sound, for the same
    /// limit and with the same stamp: without the sound its picture is copied, which takes a moment.
    @concurrent static func convert(_ source: ClipSource, maxBytes: Int, removingSound: Bool, stamp: StampDrawing? = nil,
                                    sounding: PreparedClip? = nil) async throws -> PreparedClip {
        let hasSound = source.hasSound && !removingSound
        guard let first = size(seconds: source.seconds, maxBytes: maxBytes, hasSound: hasSound) else {
            throw Failure.tooLong(fits: longest(maxBytes: maxBytes, hasSound: hasSound))
        }
        // The room the sound leaves can be enough for a larger size, and then the clip is made again for it.
        if !hasSound, let sounding, sounding.size == first, let copy = try? await withoutSound(sounding, maxBytes: maxBytes) { return copy }
        try Task.checkCancellation()
        let original = AVURLAsset(url: source.file.url)
        let asset = try await pictureAndSound(of: original, sound: hasSound)
        // A composition doesn't keep the asset it reads from, and in the app its export fails (-12780) once that's gone.
        defer { withExtendedLifetime(original) {} }
        let target = Double(maxBytes) * margin - (hasSound ? soundRate * source.seconds / 8 : 0)
        for size in sizes.drop(while: { $0 != first }) + [lastResort] {
            let stamped = if let stamp { try await stamping(stamp, on: asset, size: size) } else { nil as Stamped? }
            defer { withExtendedLifetime(stamped) {} }
            guard let session = AVAssetExportSession(asset: stamped?.asset ?? asset, presetName: size.preset) else { throw Failure.unreadable }
            session.videoComposition = stamped?.layout
            session.fileLengthLimit = Int64(target)
            if let made = try await export(session, seconds: source.seconds, size: size, maxBytes: maxBytes) { return made }
        }
        throw Failure.tooLong(fits: longest(maxBytes: maxBytes, hasSound: hasSound) * 0.8)
    }

    /// Every clip that can be posted comes from here, checked; nil when it came out over the limit.
    private static func export(_ session: AVAssetExportSession, seconds: Double, size: Size?, maxBytes: Int) async throws -> PreparedClip? {
        session.shouldOptimizeForNetworkUse = true // the index goes first, so it plays before it's all downloaded
        session.metadataItemFilter = .forSharing() // drops the location; clearing `metadata` alone keeps it
        let made = TemporaryFile(extension: "mp4")
        try await session.export(to: made.url, as: .mp4)
        try Task.checkCancellation()
        guard made.byteCount <= maxBytes else { return nil }
        let result = AVURLAsset(url: made.url)
        guard try await !saysWhere(result) else { throw Failure.keptLocation }
        guard let track = try await result.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let picture = try await track.load(.naturalSize)
        return PreparedClip(file: made, seconds: seconds, lines: Int(min(picture.width, picture.height)), size: size)
    }

    /// A finished clip's picture as it is, without the sound; nil unless the copy is that picture, whole and alone. A new
    /// conversion would spend the sound's share on the picture: measured at 7 MB, that gains 0.2 dB (PSNR) at 10 s and 1 dB at 60 s.
    private static func withoutSound(_ finished: PreparedClip, maxBytes: Int) async throws -> PreparedClip? {
        let original = AVURLAsset(url: finished.file.url)
        let asset = try await pictureAndSound(of: original, sound: false)
        defer { withExtendedLifetime(original) {} } // as in `convert`
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              let copy = try await export(session, seconds: finished.seconds, size: finished.size, maxBytes: maxBytes) else { return nil }
        let tracks = try await AVURLAsset(url: copy.file.url).load(.tracks)
        guard tracks.count == 1, let picture = try await original.loadTracks(withMediaType: .video).first else { return nil }
        let was = try await picture.load(.totalSampleDataLength, .timeRange, .naturalSize, .preferredTransform)
        let now = try await tracks[0].load(.totalSampleDataLength, .timeRange, .naturalSize, .preferredTransform)
        return was == now ? copy : nil
    }

    /// A clip with its stamp as a second, see-through picture above it, and how the two are laid out.
    private struct Stamped {
        let asset: AVAsset
        let layout: AVVideoComposition
        /// The composition reads the words from here until the export is done.
        let words: AVURLAsset, file: TemporaryFile
    }

    /// Lays the stamp over every frame. Apple's exporter puts the two pictures together itself, so no frame passes through
    /// this app: a 4K one is about 25 MB, and the share sheet has little memory. An HDR clip comes out in ordinary color,
    /// as it does without a stamp. (Core Animation's way of adding a layer to an export crashes on the simulator.)
    private static func stamping(_ stamp: StampDrawing, on asset: AVMutableComposition, size: Size) async throws -> Stamped {
        // A copy each time: a clip that goes down a size gets its words drawn again, not twice.
        guard let both = asset.mutableCopy() as? AVMutableComposition,
              let picture = both.tracks(withMediaType: .video).first else { throw Failure.unreadable }
        let turn = picture.preferredTransform
        let shown = CGRect(origin: .zero, size: picture.naturalSize).applying(turn)
        let scale = min(1, size.long / max(shown.width, shown.height), size.short / min(shown.width, shown.height))
        // An encoder takes only even sizes.
        let frame = CGSize(width: (shown.width * scale / 2).rounded() * 2, height: (shown.height * scale / 2).rounded() * 2)
        nonisolated(unsafe) let unchanging = asset // nothing edits it once `pictureAndSound` has made it
        let layout = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: unchanging)
        let file = try await seeThrough(stamp.words(size: frame), size: frame, lasting: both.duration)
        let words = AVURLAsset(url: file.url)
        guard let drawn = try await words.loadTracks(withMediaType: .video).first,
              let above = both.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.unreadable }
        try above.insertTimeRange(CMTimeRange(start: .zero, duration: both.duration), of: drawn, at: .zero)

        let fitted = AVMutableVideoCompositionLayerInstruction(assetTrack: picture)
        fitted.setTransform(turn.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
            .concatenating(CGAffineTransform(scaleX: frame.width / shown.width, y: frame.height / shown.height)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: both.duration)
        instruction.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: above), fitted] // the first is on top
        layout.instructions = [instruction]
        layout.renderSize = frame
        layout.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        layout.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        layout.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return Stamped(asset: both, layout: layout, words: words, file: file)
    }

    /// A still as a video with a clear background: the same frame at the start and halfway.
    private static func seeThrough(_ still: UIImage, size: CGSize, lasting duration: CMTime) async throws -> TemporaryFile {
        let file = TemporaryFile(extension: "mov")
        let writer = try AVAssetWriter(outputURL: file.url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [kVTCompressionPropertyKey_TargetQualityForAlpha as String: 0.9,
                                              kVTCompressionPropertyKey_AlphaChannelMode as String: kVTAlphaChannelMode_PremultipliedAlpha as String],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.unreadable }
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        if let pool = frames.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
        guard let frame = made, let picture = still.cgImage, let colors = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.unreadable }
        CVPixelBufferLockBaseAddress(frame, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(frame), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(frame), space: colors,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.clear(CGRect(origin: .zero, size: size)) // a buffer from a pool can hold anything
        context?.draw(picture, in: CGRect(origin: .zero, size: size))
        CVPixelBufferUnlockBaseAddress(frame, [])
        guard context != nil else { throw Failure.unreadable }
        for time in [CMTime.zero, CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2)] {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.unreadable }
                try await Task.sleep(for: .milliseconds(1))
            }
            guard frames.append(frame, withPresentationTime: time) else { throw writer.error ?? Failure.unreadable }
        }
        writer.endSession(atSourceTime: duration)
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.unreadable }
        return file
    }

    /// Only the picture and, if it's kept, the sound reach the export. A camera's clip also has tracks of timed notes (which
    /// way up the phone was, and others); the exporter keeps those, and any of them could say where it was filmed.
    private static func pictureAndSound(of original: AVURLAsset, sound: Bool) async throws -> AVMutableComposition {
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
