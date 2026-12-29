import AVFoundation
import Synchronization
import Testing
import UIKit
@testable import Blyg

/// Video clips in a post: the conversion Jenna chose on 2026-12-27 (shrink to fit the blyg's limit, trim in Photos past
/// about a minute, "Remove sound"), and what Studio 0.81.0 to 0.86.0 takes. The clips are generated, with a location in
/// the places an iPhone puts one. One at a time: many conversions at once starve the tests that wait on the main actor.
@Suite(.serialized)
struct ClipPrepTests {
    static let sevenMB = 7 * ClipLimit.megabyte

    @Test(arguments: [(8.0, "1280x720"), (15, "1280x720"), (20, "960x540"), (25, "960x540"), (30, "640x480"), (60, "640x480")] as [(Double, String)])
    func theSizeFollowsTheLengthAtSevenMegabytes(seconds: Double, preset: String) {
        #expect(ClipPrep.size(seconds: seconds, maxBytes: Self.sevenMB, hasSound: true)?.preset == "AVAssetExportPreset" + preset)
    }

    @Test func aboutAMinuteFitsSevenMegabytesAndLongerWithoutSoundOrOnALargerBlyg() {
        #expect(ClipPrep.size(seconds: 63, maxBytes: Self.sevenMB, hasSound: true) == nil)
        #expect(ClipPrep.size(seconds: 63, maxBytes: Self.sevenMB, hasSound: false) != nil)
        #expect(ClipPrep.size(seconds: 63, maxBytes: 49 * ClipLimit.megabyte, hasSound: true)?.preset == AVAssetExportPreset1280x720)
        #expect(PickedClip.roughly(ClipPrep.longest(maxBytes: Self.sevenMB, hasSound: true)) == "60 seconds")
        #expect(PickedClip.roughly(8.9) == "8 seconds")
        #expect(PickedClip.roughly(436) == "7 minutes")
    }

    private func tracks(_ file: TemporaryFile, _ type: AVMediaType) async throws -> [AVAssetTrack] {
        try await AVURLAsset(url: file.url).loadTracks(withMediaType: type)
    }

    @Test(arguments: [false, true])
    func aClipBecomesAnH264MP4WithNoLocationWithOrWithoutItsSound(removingSound: Bool) async throws {
        let original = try await SeededClip.make(seconds: 2)
        #expect(try await ClipPrep.saysWhere(AVURLAsset(url: original.url)), "the picked clip says where it was filmed")
        #expect(try await tracks(original, .metadata).count == 3, "and so does a track of its own, beside the camera's other notes")
        let source = try await ClipPrep.inspect(original)
        #expect(source.hasSound)

        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: removingSound)
        #expect(try await !ClipPrep.saysWhere(AVURLAsset(url: made.file.url)))
        let bytes = try Data(contentsOf: made.file.url)
        #expect(String(decoding: bytes[4..<8], as: UTF8.self) == "ftyp", "what Studio checks")
        #expect(bytes.range(of: Data("+34.0083".utf8)) == nil, "nowhere in the file at all")
        #expect(bytes.range(of: Data("2026-12-06".utf8)) == nil, "nor when it was filmed")
        #expect(try await tracks(made.file, .metadata).isEmpty, "none of the camera's notes")
        let video = try #require(try await tracks(made.file, .video).first)
        #expect(try await video.load(.formatDescriptions).first?.mediaSubType == .h264)
        #expect(try await tracks(made.file, .audio).count == (removingSound ? 0 : 1))
        #expect(abs(try await AVURLAsset(url: made.file.url).load(.duration).seconds - 2) < 0.15, "none of it is cut off")
        #expect(made.lines == 360, "a small clip isn't enlarged")
        #expect(made.label == "0:02 · 360p")
    }

    /// The bright pixels in the lower fifth of a picture, as fractions of its size: the generated sun keeps out of there at first.
    private func words(in picture: UIImage) throws -> CGRect {
        let whole = try #require(picture.cgImage)
        let (width, height) = (CGFloat(whole.width), CGFloat(whole.height))
        let lower = try #require(whole.cropping(to: CGRect(x: 0, y: height * 0.8, width: width, height: height * 0.2)))
        let box = try StampTests.whiteBox(UIImage(cgImage: lower))
        guard !box.isNull else { return box }
        return CGRect(x: box.minX / width, y: 0.8 + box.minY / height, width: box.width / width, height: box.height / height)
    }

    private func frame(of file: TemporaryFile, at seconds: Double) async throws -> UIImage {
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
        frames.appliesPreferredTrackTransform = true
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return UIImage(cgImage: try await frames.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image)
    }

    /// Way up, sound, and whether the sound is removed: the stamp mustn't bring back what the conversion drops.
    @Test(arguments: [false, true], [(true, false), (true, true), (false, false)])
    func aStampedClipHasTheStampWhereAPhotoHasItAndStillSaysNothingElse(upright: Bool, sound: (has: Bool, removed: Bool)) async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, width: 1920, height: 1080, sound: sound.has, upright: upright))
        #expect(source.metadata.date == ISO8601DateFormatter().date(from: "2026-12-07T00:31:00Z"))
        let stamp = StampDrawing(lines: ["Dec 6, 2026 · 4:31 PM"], corner: upright ? .bottomLeft : .bottomRight)
        let plain = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: sound.removed)
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: sound.removed, stamp: stamp)

        #expect(try await !ClipPrep.saysWhere(AVURLAsset(url: made.file.url)))
        let bytes = try Data(contentsOf: made.file.url)
        #expect(bytes.range(of: Data("+34.0083".utf8)) == nil && bytes.range(of: Data("2026-12-06".utf8)) == nil)
        #expect(try await tracks(made.file, .metadata).isEmpty)
        #expect(try await tracks(made.file, .audio).count == (sound.has && !sound.removed ? 1 : 0))
        #expect(try await tracks(made.file, .video).first?.load(.formatDescriptions).first?.mediaSubType == .h264)
        #expect(made.label == plain.label && made.lines == 720)
        #expect(made.file.byteCount <= Self.sevenMB)

        let still = try #require(source.still)
        let onAPhoto = try words(in: stamp.draw(on: still))
        for second in [0.0, 0.2] {
            let picture = try await frame(of: made.file, at: second), before = try await frame(of: plain.file, at: second)
            #expect(picture.size == before.size, "the same picture, the same way up")
            #expect((picture.size.height > picture.size.width) == upright)
            #expect(try words(in: before).isNull)
            let onTheClip = try words(in: picture)
            for (clip, photo) in [(onTheClip.minX, onAPhoto.minX), (onTheClip.maxX, onAPhoto.maxX), (onTheClip.minY, onAPhoto.minY), (onTheClip.maxY, onAPhoto.maxY)] {
                #expect(abs(clip - photo) < 0.01, "\(onTheClip) against \(onAPhoto)")
            }
        }
    }

    /// The second stamp on a 4K clip starts from the small copy, and must come out as if it hadn't.
    @Test(arguments: [false, true])
    func aStampPutOnTheSmallCopyIsTheSameClip(upright: Bool) async throws {
        var source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, width: 3840, height: 2160, upright: upright))
        let stamp = StampDrawing(lines: ["Dec 6, 2026 · 4:31 PM"], corner: .bottomLeft)
        let size = try #require(ClipPrep.size(seconds: source.seconds, maxBytes: Self.sevenMB, hasSound: true))
        let direct = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false, stamp: stamp)
        let small = try #require(try await ClipPrep.small(of: source, size: size))
        #expect(try await tracks(small.file, .audio).isEmpty)
        #expect(try await tracks(small.file, .metadata).isEmpty)
        source.small = small
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false, stamp: stamp)

        #expect(made.label == direct.label && made.lines == 720 && made.file.byteCount <= Self.sevenMB)
        #expect(try await tracks(made.file, .audio).count == 1)
        #expect(try await !ClipPrep.saysWhere(AVURLAsset(url: made.file.url)))
        let length = try await AVURLAsset(url: made.file.url).load(.duration).seconds, before = try await AVURLAsset(url: direct.file.url).load(.duration).seconds
        #expect(abs(length - before) < 0.05)
        for second in [0.0, 0.5, 0.95] {
            let one = try await frame(of: made.file, at: second), other = try await frame(of: direct.file, at: second)
            #expect(one.size == other.size && (one.size.height > one.size.width) == upright)
            let a = try words(in: one), b = try words(in: other)
            #expect(!a.isNull && abs(a.minX - b.minX) < 0.01 && abs(a.maxX - b.maxX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.maxY - b.maxY) < 0.01, "\(a) against \(b)")
        }
        // A copy of another size isn't used: this one would come out at 720 lines too if it were.
        let long = ClipSource(file: source.file, seconds: 20, hasSound: true, metadata: source.metadata, still: nil, small: small)
        #expect(try await ClipPrep.convert(long, maxBytes: Self.sevenMB, removingSound: false).lines == 540)
    }

    /// The exporter hands a picture already at the size asked for straight on, whatever the limit says, and one over the limit
    /// went down a size. The small copy is just such a picture.
    @Test(arguments: [(true, false), (false, false), (false, true)])
    func aClipMadeFromTheSmallCopyKeepsItsSize(removingSound: Bool, stamped: Bool) async throws {
        var source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, width: 3840, height: 2160, noisy: true))
        let small = try #require(try await ClipPrep.small(of: source, size: ClipPrep.sizes[0]))
        let limit = small.file.byteCount * 2 / 3
        source.small = small
        let made = try await ClipPrep.convert(source, maxBytes: limit, removingSound: removingSound, stamp: stamped ? StampDrawing(lines: ["Dec 6, 2026"], corner: .topLeft) : nil)
        #expect(made.lines == 720 && made.file.byteCount <= limit, "\(made.label), \(made.file.byteCount) bytes from a copy of \(small.file.byteCount)")
    }

    /// The same without a copy: a clip shared at the size it posts at. (Pure noise at 720p can't be made to fit, so this is noise shrunk from 4K.)
    @Test func aClipAlreadyAtItsSizeKeepsIt() async throws {
        let large = try await ClipPrep.inspect(SeededClip.make(seconds: 1, width: 3840, height: 2160, noisy: true))
        let source = try await ClipPrep.inspect(#require(try await ClipPrep.small(of: large, size: ClipPrep.sizes[0])).file)
        let limit = source.file.byteCount * 2 / 3
        let made = try await ClipPrep.convert(source, maxBytes: limit, removingSound: false)
        #expect(made.lines == 720 && made.file.byteCount <= limit, "\(made.label), \(made.file.byteCount) bytes from \(source.file.byteCount)")
    }

    /// Its length stays the same, and so does the sound; an ordinary 60 a second is left alone.
    @Test(arguments: [(240, false), (240, true), (120, false), (60, false)])
    func aSlowMotionClipKeepsNoMoreFramesThanCanBeSeen(fps: Int, stamped: Bool) async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, width: 1280, height: 720, fps: fps))
        let filmed = try await #require(tracks(source.file, .video).first).load(.nominalFrameRate)
        #expect(abs(filmed - Float(fps)) < 2)
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false, stamp: stamped ? StampDrawing(lines: ["Dec 6, 2026"], corner: .topLeft) : nil)
        let (rate, range) = try await #require(tracks(made.file, .video).first).load(.nominalFrameRate, .timeRange)
        #expect(abs(rate - 60) < 2 && abs(range.duration.seconds - 1) < 0.05, "\(rate) a second for \(range.duration.seconds) s")
        #expect(try await tracks(made.file, .audio).count == 1)
        #expect(made.lines == 720)
    }

    @Test func aClipThatsQuickToReadGetsNoSmallCopy() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 0.2, width: 1920, height: 1080))
        #expect(try await ClipPrep.small(of: source, size: ClipPrep.sizes[0]) == nil)
    }

    @Test func aHardStampedClipStillFitsATightLimit() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 4, width: 1280, height: 720, noisy: true))
        let made = try await ClipPrep.convert(source, maxBytes: ClipLimit.megabyte, removingSound: false, stamp: StampDrawing(lines: ["Dec 6, 2026"], corner: .topLeft))
        #expect(made.file.byteCount <= ClipLimit.megabyte)
    }

    @Test func aVideoSaysWhenAndWhereItWasFilmedOrNothing() async throws {
        let filmed = try await SeededClip.make(seconds: 0.2), copied = try await SeededClip.make(seconds: 0.2, dated: false)
        let camera = await PhotoMetadata.read(from: AVURLAsset(url: filmed.url))
        #expect(camera.timeZone == TimeZone(secondsFromGMT: -8 * 3600))
        #expect(camera.coordinate?.latitude == 34.0083 && camera.coordinate?.longitude == -118.4987)
        // The file's own date, today, is there to be mistaken for it.
        let bare = await PhotoMetadata.read(from: AVURLAsset(url: copied.url))
        #expect(FileManager.default.fileExists(atPath: copied.url.path(percentEncoded: false)) && bare.date == nil && bare.coordinate == nil)
    }

    @Test(arguments: [("2026-12-06T16:31:00-0800", "2026-12-07T00:31:00Z", -8 * 3600), ("2026-12-06T16:31:00+05:30", "2026-12-06T11:01:00Z", 19800),
                      ("2026-12-06T16:31:00.250Z", "2026-12-06T16:31:00Z", nil), ("2026-12-06", nil, nil), ("2026", nil, nil), ("last week", nil, nil)] as [(String, String?, Int?)])
    func aFilmingDateKeepsItsOwnClock(words: String, moment: String?, offset: Int?) {
        let read = PhotoMetadata.filmingDate(words)
        #expect(read?.date == moment.flatMap { ISO8601DateFormatter().date(from: $0) })
        #expect(read?.timeZone == offset.flatMap { TimeZone(secondsFromGMT: $0) })
    }

    @Test func aFilmingDateWithNoOffsetOrAnImpossibleOneIsThePhonesClock() throws {
        let clock = try #require(PhotoMetadata.filmingDate("2026-12-06T16:31:00")), impossible = try #require(PhotoMetadata.filmingDate("2026-12-06T16:31:00+9999"))
        #expect(clock.timeZone == nil && impossible.timeZone == nil && clock.date == impossible.date)
        #expect(Calendar(identifier: .gregorian).component(.hour, from: clock.date) == 16)
    }

    @Test(arguments: [("+34.0083-118.4987/", 34.0083, -118.4987), ("-33.8568+151.2153+012.500/", -33.8568, 151.2153),
                      ("+00.0000+000.0000/", nil, nil), ("+3400.50-11829.92/", nil, nil), ("the pier", nil, nil)] as [(String, Double?, Double?)])
    func aFilmingPlaceIsReadInDegrees(words: String, latitude: Double?, longitude: Double?) {
        let place = PhotoMetadata.filmingPlace(words)
        #expect(place?.latitude == latitude && place?.longitude == longitude)
    }

    /// A camera's time-lapse has its notes but no sound.
    @Test func aCamerasClipWithNoSoundConvertsToo() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, sound: false))
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false)
        #expect(try await tracks(made.file, .metadata).isEmpty)
        #expect(try await tracks(made.file, .audio).isEmpty)
    }

    @Test(arguments: [false, true])
    func anUprightClipStaysUpright(removingSound: Bool) async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1, upright: true))
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: removingSound)
        let (size, turn) = try await #require(tracks(made.file, .video).first).load(.naturalSize, .preferredTransform)
        let shown = size.applying(turn)
        #expect(abs(shown.height) > abs(shown.width))
        #expect(made.lines == 360)
    }

    @Test func aHardClipStillFitsATightLimit() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 5, width: 1280, height: 720, noisy: true))
        let limit = ClipLimit.megabyte
        #expect(source.file.byteCount > limit)
        let made = try await ClipPrep.convert(source, maxBytes: limit, removingSound: false)
        #expect(made.file.byteCount <= limit)
    }

    /// The picture as it's stored, frame by frame.
    private func storedPicture(_ file: TemporaryFile) async throws -> Data {
        let asset = AVURLAsset(url: file.url), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try #require(try await asset.loadTracks(withMediaType: .video).first), outputSettings: nil)
        reader.add(output)
        #expect(reader.startReading())
        var bytes = Data()
        while let sample = output.copyNextSampleBuffer() { if let block = sample.dataBuffer { bytes.append(try block.dataBytes()) } }
        #expect(reader.status == .completed && !bytes.isEmpty)
        return bytes
    }

    @Test(arguments: [(false, 30), (true, 30), (false, 240)])
    func withoutItsSoundAFinishedClipIsTheSamePictureAndPassesTheSameChecks(upright: Bool, fps: Int) async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 2, upright: upright, fps: fps)), stamp = StampDrawing(lines: ["Dec 6, 2026"], corner: .topLeft)
        let sounding = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false, stamp: stamp)
        let muted = try #require(try await ClipPrep.withoutSound(sounding, maxBytes: Self.sevenMB))

        let copied = try await storedPicture(muted.file), was = try await storedPicture(sounding.file)
        #expect(copied == was, "copied, not made again")
        #expect(muted.label == sounding.label && muted.size == sounding.size && muted.file != sounding.file)
        #expect(muted.file.byteCount < sounding.file.byteCount)
        let made = AVURLAsset(url: muted.file.url)
        #expect(try await made.load(.tracks).map(\.mediaType) == [.video], "no sound and no notes")
        #expect(try await !ClipPrep.saysWhere(made))
        let bytes = try Data(contentsOf: muted.file.url)
        #expect(String(decoding: bytes[4..<8], as: UTF8.self) == "ftyp")
        #expect(bytes.range(of: Data("+34.0083".utf8)) == nil && bytes.range(of: Data("2026-12-06".utf8)) == nil)
        #expect(abs(try await made.load(.duration).seconds - 2) < 0.15)
        let (size, turn, rate) = try await #require(tracks(muted.file, .video).first).load(.naturalSize, .preferredTransform, .nominalFrameRate)
        #expect((abs(size.applying(turn).height) > abs(size.applying(turn).width)) == upright && abs(rate - Float(min(fps, 60))) < 2)
        #expect(try await tracks(sounding.file, .audio).count == 1, "the finished clip keeps its sound")
        #expect(try await ClipPrep.withoutSound(sounding, maxBytes: 1000) == nil, "never over the limit")
    }

    /// As if a finished clip had kept its place and the camera's notes: the copy is made and checked like any export.
    @Test func aCopyWithoutSoundNeverCarriesAPlaceOver() async throws {
        let source = try await SeededClip.make(seconds: 1)
        #expect(try await ClipPrep.saysWhere(AVURLAsset(url: source.url)))
        let made = try #require(try await ClipPrep.withoutSound(PreparedClip(file: source, seconds: 1, lines: 360), maxBytes: Self.sevenMB))
        #expect(try await !ClipPrep.saysWhere(AVURLAsset(url: made.file.url)))
        #expect(try Data(contentsOf: made.file.url).range(of: Data("+34.0083".utf8)) == nil)
    }

    /// This one plays the same stored frames twice, and Apple's copy stores them twice.
    @Test func aCopyThatIsntExactIsRefused() async throws {
        let source = try await SeededClip.make(seconds: 1), twice = TemporaryFile(extension: "mov")
        let original = AVMovie(url: source.url), movie = try AVMutableMovie(settingsFrom: original, options: nil)
        movie.defaultMediaDataStorage = AVMediaDataStorage(url: twice.url, options: nil)
        let whole = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        try movie.insertTimeRange(whole, of: original, at: .zero, copySampleData: true)
        try movie.writeHeader(to: twice.url, fileType: .mov, options: .addMovieHeaderToDestination)
        let track = try #require(movie.tracks(withMediaType: .video).first)
        try track.insertTimeRange(whole, of: track, at: whole.end, copySampleData: false)
        try movie.writeHeader(to: twice.url, fileType: .mov, options: .addMovieHeaderToDestination)
        #expect(try await ClipPrep.withoutSound(PreparedClip(file: twice, seconds: 2, lines: 360), maxBytes: Self.sevenMB) == nil)
    }

    /// The app's own steps with real conversions: Remove sound on a stamped 4K clip, then its stamp off, copied and (when that fails) converted.
    @MainActor @Test func aLargeClipKeepsItsSizeWithoutItsSound() async throws {
        let file = try await SeededClip.make(seconds: 1, width: 3840, height: 2160, noisy: true)
        let small = try #require(try await ClipPrep.small(of: ClipPrep.inspect(file), size: ClipPrep.sizes[0]))
        let limit = small.file.byteCount * 9 / 10 // so it can't be handed on as it is
        for copies in [true, false] {
            var fromCopy: [Bool] = []
            let clip = PickedClip(load: { _ in file }, convert: {
                fromCopy.append($0.small != nil)
                var source = $0
                source.small = small // the first one too: noise this large, read from the original, goes down a size by itself
                return try await ClipPrep.convert(source, maxBytes: $1, removingSound: $2, stamp: $3)
            }, shrink: { _, _ in small }, mute: { copies ? try await ClipPrep.withoutSound($0, maxBytes: $1) : nil })
            let steps: [(String, () -> Void)] = [("picked", { clip.fit(.bytes(limit, takesPoster: false), blygTitle: "Sample") }), ("stamped", { clip.restamp { $0.setOn(true) } }),
                                                 ("without its sound", { clip.setRemovesSound(true) }), ("or its stamp", { clip.restamp { $0.setOn(false) } })]
            for (name, step) in steps {
                step()
                let end = ContinuousClock.now + .seconds(60)
                while clip.blocksPosting, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
                guard case .ready(let made) = clip.status else { Issue.record("\(name), copies \(copies): \(clip.status)"); break }
                #expect(made.lines == 720 && made.file.byteCount <= limit, "\(name), copies \(copies): \(made.label), \(made.file.byteCount) of \(limit)")
            }
            #expect(fromCopy == (copies ? [false, true] : [false, true, true, true]))
        }
    }

    @Test func stoppingACopyWithoutSoundHandsOverNothing() async throws {
        let sounding = PreparedClip(file: try await SeededClip.make(seconds: 1), seconds: 1, lines: 360)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ClipPrep.withoutSound(sounding, maxBytes: Self.sevenMB)
        }
        await #expect(throws: (any Error).self) { try await job.value }
    }

    @Test func aSilentClipSaysSoAndAClipThatsTooLongSaysHowMuchFits() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 4, sound: false))
        #expect(!source.hasSound)
        await #expect(throws: ClipPrep.Failure.tooLong(fits: ClipPrep.longest(maxBytes: 200_000, hasSound: false))) {
            try await ClipPrep.convert(source, maxBytes: 200_000, removingSound: false)
        }
    }

    @Test func aFileThatIsntAVideoCantBeRead() async throws {
        let file = TemporaryFile(extension: "mov")
        try Data("not a video".utf8).write(to: file.url)
        await #expect(throws: ClipPrep.Failure.unreadable) { try await ClipPrep.inspect(file) }
    }

    @Test func thePosterIsASmallJPEGWithNoLocation() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 2, width: 1920, height: 1080))
        let poster = try #require(source.still.flatMap(ClipPrep.poster))
        #expect(poster.count <= ClipPrep.maxPosterBytes)
        #expect(PhotoMetadata.read(from: poster).coordinate == nil)
    }

    @Test func aTemporaryFileGoesWithItsLastUser() throws {
        var file: TemporaryFile? = TemporaryFile(extension: "mov")
        let path = try #require(file?.url.path(percentEncoded: false))
        try Data([1]).write(to: #require(file?.url))
        #expect(FileManager.default.fileExists(atPath: path))
        file = nil
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}

/// `GET {api}/settings` as Studio answers it, cut to the fields read (0.86.0's were read on the sandbox, 2026-12-27).
struct ClipLimitTests {
    private let api = URL(string: "https://sample.example/api")!

    @Test(arguments: [
        (#"{"videoClipMb":7,"videoClipsMax":100,"videoClipMbCeiling":49}"#, ClipLimit.bytes(7_340_032, takesPoster: true)),
        (#"{"videoClipMb":49,"videoClipsMax":100,"videoClipMbCeiling":49}"#, .bytes(51_380_224, takesPoster: true)),
        (#"{"videoClipMb":7,"videoClipsMax":100}"#, .bytes(7_340_032, takesPoster: false)),
        (#"{"videoClipMb":20,"videoClipsMax":100}"#, .bytes(8_323_072, takesPoster: false)), // 0.81.0 carried no more
        (#"{"videoClipMb":7,"videoClipsMax":0,"videoClipMbCeiling":49}"#, .off),
        (#"{"siteTitle":"An older Studio"}"#, .unsupported),
    ])
    func theSettingsSayWhichClipsABlygTakes(body: String, limit: ClipLimit) async {
        let transport = FakeTransport(["GET https://sample.example/api/settings": (200, body)])
        #expect(await StudioClient(api: api, token: "t", transport: transport).clipLimit() == limit)
        #expect(transport.sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    @Test(arguments: [403, 500, -1])
    func settingsThatCantBeReadMeanStudiosDefault(status: Int) async {
        let transport = FakeTransport(["GET https://sample.example/api/settings": (status, "{}")])
        #expect(await StudioClient(api: api, token: "t", transport: transport).clipLimit() == .bytes(7_340_032, takesPoster: false))
    }
}

struct ClipPostingTests {
    private let api = URL(string: "https://sample.example/api")!
    private let origin = URL(string: "https://sample.example/")!

    private func clipFile(_ words: String = "clip bytes") throws -> TemporaryFile {
        let file = TemporaryFile(extension: "mp4")
        try Data(words.utf8).write(to: file.url)
        return file
    }

    private func transport(media: (Int, String)) -> FakeTransport {
        let item = #"{"id":"d1","revision":1,"kind":"fragment","status":"draft","version":0,"contentMd":"Hi"}"#
        return FakeTransport(["POST https://sample.example/api/items": (201, item), "POST https://sample.example/api/media": media,
                              "PATCH https://sample.example/api/items/d1": (200, item),
                              "POST https://sample.example/api/items/d1/publish": (200, #"{"ok":true,"version":1,"revision":4}"#)])
    }

    @Test func aClipGoesUpAsAnMP4WithItsPosterAndJoinsThePostLikeAPhoto() async throws {
        let transport = transport(media: (201, #"{"id":"m1","url":"https://sample.example/media/m1/a.p.mp4","mime":"video/mp4","revision":2}"#))
        let poster = Poster(client: StudioClient(api: api, token: "t", transport: transport), origin: origin)
        let steps = Mutex<[String]>([])
        let photo = MediaUpload(data: Data([1]), filename: "photo.jpg", mimeType: "image/jpeg", alt: "")
        let draft = PostDraft(text: "Hi", photos: [photo, .clip(try clipFile(), alt: "The woods", poster: Data("still".utf8))])
        _ = try await poster.post(draft) { step in steps.withLock { $0.append(step.label) } }

        #expect(steps.withLock { $0 } == ["Sending…", "Uploading photo 1 of 2", "Uploading video 2 of 2", "Publishing…"])
        let upload = try #require(transport.sent.last { $0.url?.lastPathComponent == "media" })
        let body = String(decoding: try #require(upload.httpBody), as: UTF8.self)
        #expect(body.contains("name=\"file\"; filename=\"clip.mp4\"\r\nContent-Type: video/mp4\r\n\r\nclip bytes\r\n--"))
        #expect(body.contains("name=\"poster\"; filename=\"poster.jpg\"\r\nContent-Type: image/jpeg\r\n\r\nstill\r\n--"))
        #expect(body.contains("name=\"alt\"\r\n\r\nThe woods\r\n"))
        #expect(upload.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        let patched = transport.sent.first { $0.httpMethod == "PATCH" }
        let patch = try #require(patched?.httpBody)
        #expect(String(decoding: patch, as: UTF8.self).contains(#"![The woods](https:\/\/sample.example\/media\/m1\/a.p.mp4)"#),
                "the whole address, or Studio leaves out the still")
    }

    /// Studio 0.81.0 refuses a form field it doesn't know.
    @Test func noPosterFieldWithoutAPoster() throws {
        let form = Requests.mediaForm(.clip(try clipFile(), alt: "", poster: nil), itemId: "d1", expectedRevision: 1, boundary: "b")
        #expect(!String(decoding: form.before, as: UTF8.self).contains("poster"))
    }

    @Test func aClipIsNeverSentToABlygThatIsntHTTPS() async throws {
        let transport = transport(media: (201, "{}"))
        let client = StudioClient(api: URL(string: "http://sample.example/api")!, token: "t", transport: transport)
        await #expect(throws: StudioClient.needsHTTPS) {
            try await client.uploadMedia(.clip(try clipFile(), alt: "", poster: nil), itemId: "d1", expectedRevision: 1)
        }
        #expect(transport.sent.isEmpty)
    }

    @Test(arguments: [(413, "a clip may be at most 7 MB", "The blyg's Studio refused the video: a clip may be at most 7 MB."),
                      (413, "video clips are turned off in Settings", "The blyg's Studio refused the video: video clips are turned off in Settings."),
                      (415, "unsupported type video/mp4", "The blyg's Studio doesn't take video clips. It needs Studio 0.81.0 or later.")])
    func aRefusedClipSaysWhyAndThatADraftWasSaved(status: Int, message: String, says: String) async throws {
        let transport = transport(media: (status, #"{"code":"too-large","message":"\#(message)"}"#))
        let poster = Poster(client: StudioClient(api: api, token: "t", transport: transport), origin: origin)
        do throws(PostFailure) {
            _ = try await poster.post(PostDraft(text: "Hi", photos: [.clip((try? clipFile())!, alt: "", poster: nil)]))
            Issue.record("it posted")
        } catch {
            #expect(Poster.describe(error, blygTitle: "Sample") == says + " A draft was saved in Studio; you can finish it there.")
        }
    }
}

/// A clip in a draft: when it holds up Post, and what it does when the blyg or the sound changes.
@MainActor
struct PickedClipTests {
    /// The conversions asked for, answered without converting anything.
    final class Conversions {
        var asked: [(maxBytes: Int, removingSound: Bool)] = []
        var stamps: [StampDrawing?] = []
        var gate: Gate?
        /// The small copies asked for, and whether each conversion was given one.
        var copies: [ClipPrep.Size] = []
        var fromCopy: [Bool] = []
        var copyGate: Gate?
        /// Whether a finished clip can have its sound taken out, and which ones did. Each is told by its lines: 1 for the first conversion.
        var canMute = false
        var muted: [Int] = []
        var muteFails = false
        var muteGate: Gate?
        /// Finishes though it was stopped, as an export already past its last check does.
        var ignoresStopping = false
    }

    private func clip(_ conversions: Conversions, seconds: Double = 1, stamp: PhotoStamp = PhotoStamp(), dated: Bool = true) -> PickedClip {
        PickedClip(load: { _ in try await SeededClip.make(seconds: seconds, dated: dated) }, stamp: stamp, convert: { source, maxBytes, removingSound, stamp in
            conversions.asked.append((maxBytes, removingSound))
            conversions.stamps.append(stamp)
            conversions.fromCopy.append(source.small != nil)
            await conversions.gate?.wait()
            if !conversions.ignoresStopping { try Task.checkCancellation() }
            if source.seconds > 1.5 { throw ClipPrep.Failure.tooLong(fits: 61) }
            guard conversions.canMute else { return PreparedClip(file: source.file, seconds: source.seconds, lines: 720) }
            return PreparedClip(file: source.file, seconds: source.seconds, lines: conversions.asked.count,
                                size: ClipPrep.size(seconds: source.seconds, maxBytes: maxBytes, hasSound: !removingSound))
        }, shrink: { source, size in
            conversions.copies.append(size)
            await conversions.copyGate?.wait()
            try Task.checkCancellation()
            return SmallCopy(file: source.file, size: size)
        }, mute: { made, _ in
            conversions.muted.append(made.lines)
            await conversions.muteGate?.wait()
            if conversions.muteFails { throw AVError(.diskFull) }
            return PreparedClip(file: made.file, seconds: made.seconds, lines: made.lines + 100, size: made.size)
        })
    }

    private func isReady(_ clip: PickedClip) -> Bool { if case .ready = clip.status { true } else { false } }

    @Test func itWaitsForItsBlygsLimitThenConvertsAndLetsPostGo() async throws {
        let conversions = Conversions()
        let clip = clip(conversions)
        #expect(clip.blocksPosting && clip.upload == nil)
        await until { clip.source != nil }
        #expect(clip.status == .converting && conversions.asked.isEmpty, "nothing to aim for yet")
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) }
        #expect(!clip.blocksPosting)
        #expect(conversions.asked.map(\.maxBytes) == [5_000_000])
        #expect(clip.upload?.mimeType == "video/mp4" && clip.upload?.poster == nil)
    }

    @Test func thePosterComesOutOfTheClipsRoomWhenTheStudioTakesOne() async throws {
        let conversions = Conversions()
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: true), blygTitle: "Sample")
        await until { isReady(clip) }
        let poster = try #require(clip.upload?.poster)
        #expect(conversions.asked.map(\.maxBytes) == [5_000_000 - poster.count])
    }

    @Test func anotherLimitOrRemovingTheSoundConvertsAgainAndTheSameLimitDoesnt() async throws {
        let conversions = Conversions()
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) }
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        #expect(isReady(clip))
        clip.fit(nil, blygTitle: "Other")
        #expect(clip.blocksPosting, "the next blyg's limit isn't known, so this one's file mustn't go to it")
        clip.fit(.bytes(9_000_000, takesPoster: false), blygTitle: "Other")
        await until { isReady(clip) }
        clip.setRemovesSound(true)
        #expect(clip.blocksPosting, "the file with sound mustn't go")
        await until { isReady(clip) }
        #expect(conversions.asked.map(\.maxBytes) == [5_000_000, 9_000_000, 9_000_000])
        #expect(conversions.asked.map(\.removingSound) == [false, false, true])
    }

    /// The first conversion must not bring the sound back, and must be over before the next one starts: the share sheet hasn't the memory for two.
    @Test func aConversionOvertakenByAChangeIsDropped() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.gate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { conversions.asked.count == 1 }
        clip.setRemovesSound(true)
        clip.restamp { $0.setOn(true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(clip.blocksPosting && conversions.asked.count == 1, "the first is still stopping")
        gate.release()
        await until { isReady(clip) }
        #expect(clip.removesSound)
        #expect(conversions.asked.map(\.removingSound) == [false, true], "the one overtaken before it began never starts")
        #expect(conversions.stamps.last??.corner == .bottomRight)
    }

    // MARK: The date stamp

    @Test func theStampIsInTheClipItsStillAndItsDescriptionAndAnyChangeConvertsAgain() async throws {
        let conversions = Conversions()
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: true), blygTitle: "Sample")
        await until { isReady(clip) }
        let plainStill = clip.upload?.poster
        clip.alt = "The pier"
        #expect(clip.upload?.alt == "The pier")

        clip.restamp { $0.setOn(true) }
        #expect(clip.blocksPosting && clip.upload == nil, "the clip without its stamp mustn't go")
        await until { isReady(clip) }
        let line = try #require(clip.stamp.dateLine)
        #expect(conversions.stamps.last == StampDrawing(lines: [line], corner: .bottomRight))
        #expect(clip.upload?.poster != plainStill)
        #expect(clip.upload?.alt == "The pier. \(try #require(clip.stamp.sentence))")

        clip.restamp { $0.setCorner(.topLeft) }
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        #expect(conversions.stamps.last??.corner == .topLeft)
        clip.restamp { $0.setOn(false) }
        #expect(isReady(clip), "made before, so there's nothing to wait for")
        #expect(conversions.stamps == [nil, StampDrawing(lines: [line], corner: .bottomRight), StampDrawing(lines: [line], corner: .topLeft)])
        #expect(clip.upload?.poster == plainStill && clip.upload?.alt == "The pier")
        clip.restamp { $0.setCorner(.topRight) }
        #expect(isReady(clip), "with the stamp off its corner changes nothing")
    }

    /// The first conversion reads the original, for the best picture. The copy is made once it's ready, and the next stamp waits for it.
    @Test func laterStampsStartFromOneSmallCopy() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.copyGate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) && conversions.copies.count == 1 }
        #expect(!clip.blocksPosting, "the copy is for later, so Post doesn't wait for it")
        clip.restamp { $0.setOn(true) }
        clip.restamp { $0.setCorner(.topLeft) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(conversions.asked.count == 1 && clip.blocksPosting, "never both at once")
        gate.release()
        await until { isReady(clip) }
        clip.restamp { $0.setCorner(.topRight) }
        await until { isReady(clip) }
        #expect(conversions.fromCopy == [false, true, true] && conversions.copies == [ClipPrep.sizes[0]])
        #expect(conversions.stamps.map { $0?.corner } == [nil, .topLeft, .topRight])

        // A much smaller blyg wants another size, so it's read from the original again and gets a copy of its own.
        clip.fit(.bytes(300_000, takesPoster: false), blygTitle: "Small")
        await until { isReady(clip) && conversions.copies.count == 2 }
        #expect(conversions.fromCopy.last == false && conversions.copies.last != ClipPrep.sizes[0])
    }

    // MARK: Without its sound

    private func made(_ clip: PickedClip) -> Int? { if case .ready(let made) = clip.status { made.lines } else { nil } }

    /// Always from the finished clip with the same limit and stamp, whichever order they were asked for in.
    @Test func removingTheSoundCopiesTheFinishedClipWithTheSameLimitAndStamp() async throws {
        let conversions = Conversions()
        conversions.canMute = true
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { made(clip) == 1 }
        clip.setRemovesSound(true)
        await until { made(clip) == 101 }
        #expect(conversions.asked.count == 1, "copied, not converted")
        clip.restamp { $0.setOn(true) }
        await until { made(clip) == 2 }
        #expect(conversions.asked.last?.removingSound == true && conversions.muted == [1], "none has this stamp and its sound yet")
        clip.setRemovesSound(false)
        await until { made(clip) == 3 }
        clip.restamp { $0.setCorner(.topLeft) }
        await until { made(clip) == 4 }
        #expect(conversions.asked.map(\.removingSound) == [false, true, false, false] && conversions.fromCopy == [false, true, true, true])
        clip.setRemovesSound(true)
        await until { made(clip) == 104 }
        #expect(conversions.muted == [1, 4])
        clip.fit(.bytes(9_000_000, takesPoster: false), blygTitle: "Other")
        await until { made(clip) == 5 }
        #expect(conversions.muted == [1, 4], "another blyg's clip is never the start")
    }

    @Test func removingTheSoundDoesntWaitForTheSmallCopyAndTheNextStampStillDoes() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.canMute = true
        conversions.copyGate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) && conversions.copies.count == 1 }
        clip.setRemovesSound(true)
        await until { made(clip) == 101 }
        #expect(!clip.blocksPosting && conversions.asked.count == 1)
        clip.restamp { $0.setOn(true) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(clip.blocksPosting && conversions.asked.count == 1)
        gate.release()
        await until { made(clip) == 2 }
        #expect(conversions.fromCopy == [false, true] && conversions.copies.count == 1)
    }

    @Test func soundThatCantBeTakenOutOrLeavesRoomForALargerSizeIsConvertedAsBefore() async throws {
        let failing = Conversions(), gate = Gate()
        failing.canMute = true
        failing.muteFails = true
        failing.copyGate = gate
        let clip = clip(failing)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) && failing.copies.count == 1 }
        clip.setRemovesSound(true)
        await until { failing.muted == [1] }
        try await Task.sleep(for: .milliseconds(50))
        #expect(failing.asked.count == 1, "a conversion waits for the small copy")
        gate.release()
        await until { made(clip) == 2 }
        #expect(failing.asked.map(\.removingSound) == [false, true] && failing.fromCopy == [false, true])

        // Without its sound this one has room for 720p; with it, for 540p.
        let larger = Conversions()
        larger.canMute = true
        let other = self.clip(larger)
        other.fit(.bytes(447_000, takesPoster: false), blygTitle: "Small")
        await until { isReady(other) }
        other.setRemovesSound(true)
        await until { made(other) == 2 }
        #expect(larger.muted.isEmpty && larger.asked.map(\.removingSound) == [false, true])
    }

    @Test func soundPutBackDuringACopyStays() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.canMute = true
        conversions.muteGate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { isReady(clip) }
        clip.setRemovesSound(true)
        await until { conversions.muted == [1] }
        #expect(clip.blocksPosting, "the file with sound mustn't go")
        clip.setRemovesSound(false)
        #expect(made(clip) == 1)
        gate.release()
        try await Task.sleep(for: .milliseconds(50))
        #expect(made(clip) == 1 && conversions.asked.count == 1)
    }

    /// The stopped conversion leaves the very clip that's wanted, which mustn't be taken for one to mute.
    @Test func quickTapsNeverTakeOutSoundThatsWanted() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.canMute = true
        conversions.ignoresStopping = true
        conversions.gate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { conversions.asked.count == 1 }
        clip.setRemovesSound(true)
        clip.setRemovesSound(false)
        gate.release()
        await until { isReady(clip) }
        #expect(conversions.muted.isEmpty && conversions.asked.allSatisfy { !$0.removingSound })
    }

    @Test func aVideoThatCantBeStampedGetsNoSmallCopy() async throws {
        let conversions = Conversions(), clip = clip(conversions, dated: false)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(conversions.copies.isEmpty)
    }

    @Test func aRememberedStampIsThereFromTheStartAndAVideoWithNoDateGetsNone() async throws {
        let choice = PhotoStamp(isOn: true, corner: .topRight, showsPlace: true)
        let conversions = Conversions(), dated = clip(conversions, stamp: choice)
        dated.fit(.assumed, blygTitle: "Sample")
        await until { isReady(dated) }
        #expect(conversions.stamps.count == 1 && conversions.stamps.last??.corner == .topRight)
        #expect(!dated.stamp.showsPlace && dated.stamp.canShowPlace, "Place starts off")

        let others = Conversions(), undated = clip(others, stamp: choice, dated: false)
        undated.fit(.assumed, blygTitle: "Sample")
        await until { isReady(undated) }
        undated.restamp { $0.setOn(true) }
        #expect(!undated.stamp.isPossible && !undated.stamp.isOn && isReady(undated))
        #expect(others.stamps == [nil] && undated.upload?.alt == "")
    }

    @Test func postWaitsForThePlaceAndRemovingTheClipDropsTheLookup() async throws {
        let conversions = Conversions()
        let clip = clip(conversions, stamp: PhotoStamp(isOn: true))
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        clip.restamp { _ = $0.setPlace(true) }
        #expect(isReady(clip) && clip.blocksPosting, "nothing to convert until the name is in, and nothing goes without it")
        clip.restamp { $0.placeAnswered(.found("Santa Monica, CA")) }
        await until { isReady(clip) }
        #expect(!clip.blocksPosting && conversions.stamps.count == 2)
        #expect(conversions.stamps.last??.lines.last == "Santa Monica, CA")
        #expect(clip.upload?.alt.hasSuffix("Santa Monica, CA.") == true)

        clip.restamp { $0.placeAnswered(.failed("No")) }
        clip.restamp { _ = $0.setPlace(true); $0.lookup = Task { try? await Task.sleep(for: .seconds(60)) } }
        let lookup = try #require(clip.stamp.lookup)
        clip.cancel()
        #expect(lookup.isCancelled && clip.stamp.lookup == nil)
    }

    @Test func aBlygThatTakesNoClipsSaysWhyAndAnotherBlygCanStillTakeIt() async throws {
        let clip = clip(Conversions())
        clip.fit(.off, blygTitle: "Sample")
        #expect(clip.status == .failed("Video clips are turned off in Sample's Studio settings."))
        await until { clip.source != nil }
        #expect(clip.status == .failed("Video clips are turned off in Sample's Studio settings."))
        clip.fit(.unsupported, blygTitle: "Older")
        #expect(clip.status == .failed("Older's Studio doesn't take video clips yet. It needs Studio 0.81.0 or later."))
        clip.fit(.assumed, blygTitle: "Third")
        await until { isReady(clip) }
    }

    @Test func aClipThatsTooLongSaysHowMuchFitsAndHoldsUpPost() async throws {
        let clip = clip(Conversions(), seconds: 2)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { clip.status == .failed("This video is too long for Sample: about 60 seconds fit. Trim it in Photos and add it again.") }
        #expect(clip.blocksPosting)
    }

    @Test func aVideoThatNeverCameSaysWhatToTryAndABrokenOneSaysSo() async throws {
        let clip = PickedClip(load: { _ in throw URLError(.cannotOpenFile) })
        await until { clip.status == .failed(PickedClip.neverCame) }
        clip.fit(.assumed, blygTitle: "Sample")
        #expect(clip.status == .failed(PickedClip.neverCame))

        let broken = PickedClip(load: { _ in
            let file = TemporaryFile(extension: "mov")
            try Data("not a video".utf8).write(to: file.url)
            return file
        })
        await until { broken.status == .failed("Couldn't read that video.") }
    }
}
