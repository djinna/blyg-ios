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

    /// The finished clip has a stamp that isn't asked for here, as never happens in the app: only a copy can have it.
    @Test(arguments: [false, true])
    func removingTheSoundOfAFinishedClipCopiesItsPictureAndPassesTheSameChecks(upright: Bool) async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 2, upright: upright)), stamp = StampDrawing(lines: ["Dec 6, 2026"], corner: .topLeft)
        let sounding = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false, stamp: stamp)
        let muted = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: true, sounding: sounding)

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
        let (size, turn) = try await #require(tracks(muted.file, .video).first).load(.naturalSize, .preferredTransform)
        #expect((abs(size.applying(turn).height) > abs(size.applying(turn).width)) == upright)
        #expect(try await tracks(sounding.file, .audio).count == 1, "the finished clip keeps its sound")
    }

    /// Without its sound this clip has room for 720p; with it, for 540p.
    @Test func aClipThatComesOutLargerWithoutItsSoundIsMadeAgain() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 2, width: 1280, height: 720)), limit = 895_000
        let sounding = try await ClipPrep.convert(source, maxBytes: limit, removingSound: false)
        #expect(sounding.lines == 540)
        #expect(try await ClipPrep.convert(source, maxBytes: limit, removingSound: true, sounding: sounding).lines == 720)
    }

    @Test func aFinishedClipThatCantBeCopiedIsMadeAgainFromTheOriginal() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1))
        let broken = TemporaryFile(extension: "mp4")
        try Data("not a video".utf8).write(to: broken.url)
        let size = ClipPrep.size(seconds: 1, maxBytes: Self.sevenMB, hasSound: false)
        for sounding in [broken, TemporaryFile(extension: "mp4")].map({ PreparedClip(file: $0, seconds: 1, lines: 360, size: size) }) {
            let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: true, sounding: sounding)
            #expect(made.lines == 360)
            #expect(try await tracks(made.file, .audio).isEmpty)
            #expect(try await tracks(made.file, .video).count == 1)
        }
    }

    /// As if a finished clip had kept its place and the camera's notes: the copy is made and checked like any export.
    @Test func aCopyNeverCarriesAPlaceOver() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1))
        #expect(try await ClipPrep.saysWhere(AVURLAsset(url: source.file.url)))
        let size = ClipPrep.size(seconds: 1, maxBytes: Self.sevenMB, hasSound: false)
        let made = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: true, sounding: PreparedClip(file: source.file, seconds: 1, lines: 360, size: size))
        #expect(try await !ClipPrep.saysWhere(AVURLAsset(url: made.file.url)))
        #expect(try Data(contentsOf: made.file.url).range(of: Data("+34.0083".utf8)) == nil)
    }

    @Test func stoppingACopyHandsOverNothing() async throws {
        let source = try await ClipPrep.inspect(SeededClip.make(seconds: 1))
        let sounding = try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: false)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ClipPrep.convert(source, maxBytes: Self.sevenMB, removingSound: true, sounding: sounding)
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
        /// The finished clips handed over to take the sound from.
        var soundings: [PreparedClip?] = []
        var gate: Gate?
        /// Finishes though it was stopped, as an export already past its last check would.
        var ignoresStopping = false
        var fails = false
        /// How many conversions find the phone full.
        var full = 0
        /// The size of the files made, which say how they were asked for; nil hands back the picked video's own.
        var bytes: Int?

        static func words(_ maxBytes: Int, _ removingSound: Bool, _ stamp: StampDrawing?) -> String {
            "\(maxBytes) \(removingSound) \(stamp.map { "\($0.lines) \($0.corner)" } ?? "plain");"
        }

        func file(_ words: String, bytes: Int) throws -> TemporaryFile {
            let file = TemporaryFile(extension: "mp4")
            try Data(words.utf8).write(to: file.url)
            let handle = try FileHandle(forWritingTo: file.url)
            try handle.truncate(atOffset: UInt64(bytes)) // takes no room on disk
            try handle.close()
            return file
        }
    }

    private func clip(_ conversions: Conversions, seconds: Double = 1, stamp: PhotoStamp = PhotoStamp(), dated: Bool = true) -> PickedClip {
        PickedClip(load: { _ in try await SeededClip.make(seconds: seconds, dated: dated) }, stamp: stamp, convert: { source, maxBytes, removingSound, stamp, sounding in
            conversions.asked.append((maxBytes, removingSound))
            conversions.stamps.append(stamp)
            conversions.soundings.append(sounding)
            await conversions.gate?.wait()
            if conversions.full > 0 { conversions.full -= 1; throw AVError(.diskFull) }
            if !conversions.ignoresStopping { try Task.checkCancellation() }
            if source.seconds > 1.5 { throw ClipPrep.Failure.tooLong(fits: 61) }
            if conversions.fails { throw ClipPrep.Failure.unreadable }
            let file = try conversions.bytes.map { try conversions.file(Conversions.words(maxBytes, removingSound, stamp), bytes: $0) }
            return PreparedClip(file: file ?? source.file, seconds: source.seconds, lines: 720)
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

    /// The slow first conversion finishes last, and must not bring the sound back.
    @Test func aConversionOvertakenByAChangeIsDropped() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.gate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Sample")
        await until { conversions.asked.count == 1 }
        clip.setRemovesSound(true)
        await until { conversions.asked.count == 2 }
        #expect(clip.blocksPosting)
        gate.release()
        await until { isReady(clip) }
        #expect(clip.removesSound)
    }

    // MARK: Going back to a clip already made

    private func path(_ clip: PickedClip) -> String? { clip.upload?.file?.url.path(percentEncoded: false) }
    private func exists(_ path: String?) -> Bool { path.map { FileManager.default.fileExists(atPath: $0) } ?? false }

    /// The file about to be posted was made for just what's chosen now.
    private func expectFits(_ clip: PickedClip, limit: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let upload = try #require(clip.upload, sourceLocation: sourceLocation)
        let words = Conversions.words(limit - (upload.poster?.count ?? 0), clip.removesSound, clip.stamp.drawing)
        let file = try FileHandle(forReadingFrom: try #require(upload.file).url)
        #expect(try file.read(upToCount: words.utf8.count) == Data(words.utf8), "\(words)", sourceLocation: sourceLocation)
    }

    @Test func everyClipAlreadyMadeIsReadyAtOnceWhenChosenAgain() async throws {
        let conversions = Conversions(), limit = ClipLimit.bytes(5_000_000, takesPoster: true)
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(limit, blygTitle: "Sample")
        await until { isReady(clip) }
        let changes: [(PickedClip) -> Void] = [{ $0.setRemovesSound(true) }, { $0.restamp { $0.setOn(true) } }, { $0.setRemovesSound(false) },
                                               { $0.restamp { $0.setCorner(.topLeft) } }]
        for change in changes {
            change(clip)
            #expect(clip.blocksPosting, "never made this way")
            await until { isReady(clip) }
            try expectFits(clip, limit: 5_000_000)
        }
        #expect(conversions.asked.count == 5)
        // All the way back, and to another blyg that takes as much.
        let back: [(PickedClip) -> Void] = [{ $0.restamp { $0.setCorner(.bottomRight) } }, { $0.setRemovesSound(true) }, { $0.restamp { $0.setOn(false) } },
                                            { $0.setRemovesSound(false) }, { $0.fit(nil, blygTitle: "Other"); $0.fit(limit, blygTitle: "Other") }]
        for change in back {
            change(clip)
            #expect(!clip.blocksPosting, "at once")
            try expectFits(clip, limit: 5_000_000)
        }
        #expect(conversions.asked.count == 5)
        // The same limit on a Studio that takes no still leaves the clip more room.
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Third")
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        try expectFits(clip, limit: 5_000_000)
        #expect(conversions.asked.last?.maxBytes == 5_000_000)
    }

    @Test func removingTheSoundIsHandedTheFinishedClipWithTheSameLimitAndStampOnly() async throws {
        let conversions = Conversions()
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: true), blygTitle: "Sample")
        await until { isReady(clip) }
        let plain = try #require(clip.upload?.file)
        clip.setRemovesSound(true)
        await until { isReady(clip) }
        #expect(conversions.soundings.map(\.?.file) == [nil, plain])
        clip.restamp { $0.setOn(true) }
        await until { isReady(clip) }
        clip.fit(.bytes(9_000_000, takesPoster: true), blygTitle: "Other")
        await until { isReady(clip) }
        #expect(conversions.soundings.map(\.?.file) == [nil, plain, nil, nil])
    }

    /// Stopped conversions finish anyway, all at once and after the last tap.
    @Test(arguments: [false, true])
    func quickTapsBackAndForthEndOnWhatWasChosenLast(ignoresStopping: Bool) async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.bytes = 1000
        conversions.ignoresStopping = ignoresStopping
        let clip = clip(conversions)
        clip.fit(.bytes(5_000_000, takesPoster: true), blygTitle: "Sample")
        await until { isReady(clip) }
        conversions.gate = gate
        for tap in 1...6 {
            clip.setRemovesSound(!clip.removesSound)
            clip.restamp { $0.setOn(tap % 2 == 1) }
            #expect(isReady(clip) == (tap % 2 == 0), "only the clip as it was picked is made")
            if tap % 2 == 1 { await until { conversions.asked.last?.removingSound == true && conversions.stamps.last == clip.stamp.drawing } }
        }
        #expect(!clip.removesSound && !clip.stamp.isOn && isReady(clip))
        try expectFits(clip, limit: 5_000_000)
        gate.release()
        for _ in 0..<50 { await Task.yield() }
        try expectFits(clip, limit: 5_000_000)
        // What was stopped was never kept.
        clip.setRemovesSound(true)
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        try expectFits(clip, limit: 5_000_000)
    }

    @Test func aBlygChosenDuringAConversionNeverGetsTheOtherOnesClip() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.bytes = 1000
        conversions.ignoresStopping = true
        conversions.gate = gate
        let clip = clip(conversions)
        clip.fit(.bytes(9_000_000, takesPoster: false), blygTitle: "Large")
        await until { conversions.asked.count == 1 }
        clip.fit(nil, blygTitle: "Small")
        gate.release()
        for _ in 0..<50 { await Task.yield() }
        #expect(clip.blocksPosting && clip.upload == nil, "its limit isn't known yet")
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Small")
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        try expectFits(clip, limit: 5_000_000)
        clip.fit(.off, blygTitle: "None")
        #expect(clip.blocksPosting && clip.upload == nil, "a kept clip doesn't go where none are taken")
        clip.fit(.bytes(5_000_000, takesPoster: false), blygTitle: "Small")
        #expect(isReady(clip) && conversions.asked.map(\.maxBytes) == [9_000_000, 5_000_000])
    }

    @Test func aFailedConversionIsTriedAgainAndTheClipBeforeItIsStillThere() async throws {
        let conversions = Conversions()
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        conversions.fails = true
        clip.setRemovesSound(true)
        await until { clip.status == .failed("Couldn't convert that video.") }
        #expect(clip.upload == nil)
        clip.setRemovesSound(false)
        #expect(isReady(clip) && conversions.asked.count == 2)
        conversions.fails = false
        clip.setRemovesSound(true)
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        #expect(conversions.asked.count == 3)
    }

    @Test func withNoRoomLeftTheKeptClipsGoAndItsTriedOnceMore() async throws {
        let conversions = Conversions()
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        let first = path(clip)
        conversions.full = 1
        clip.setRemovesSound(true)
        await until { isReady(clip) }
        #expect(conversions.asked.map(\.removingSound) == [false, true, true] && conversions.soundings[1] != nil && conversions.soundings[2] == nil)
        conversions.soundings = []
        #expect(!exists(first), "the clip handed over goes too")
        // Still full: it says so after the second try, and with nothing left to let go of there's no second one.
        conversions.full = .max
        clip.setRemovesSound(false)
        await until { clip.status == .failed("Couldn't convert that video.") }
        #expect(conversions.asked.count == 5 && clip.upload == nil)
        clip.restamp { $0.setOn(true) }
        await until { clip.status == .failed("Couldn't convert that video.") }
        #expect(conversions.asked.count == 6)
    }

    /// The conversion that was stopped finds the phone full after the person has gone back.
    @Test func aStoppedConversionWithNoRoomLeavesTheKeptClips() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        conversions.gate = gate
        conversions.full = 1
        clip.setRemovesSound(true)
        await until { conversions.asked.count == 2 }
        clip.setRemovesSound(false)
        gate.release()
        await until { conversions.full == 0 }
        for _ in 0..<50 { await Task.yield() }
        clip.fit(nil, blygTitle: "Other")
        clip.fit(.assumed, blygTitle: "Other")
        #expect(isReady(clip) && conversions.asked.count == 2)
    }

    @Test func aPlaceFoundLateIsStampedAndTurningItOffGoesBackAtOnce() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.bytes = 1000
        let clip = clip(conversions, stamp: PhotoStamp(isOn: true)), limit = ClipLimit.bytes(5_000_000, takesPoster: true)
        clip.fit(limit, blygTitle: "Sample")
        await until { isReady(clip) }
        clip.restamp { _ = $0.setPlace(true) }
        conversions.gate = gate
        clip.setRemovesSound(true)
        await until { conversions.asked.count == 2 }
        clip.restamp { $0.placeAnswered(.found("Santa Monica, CA")) } // while the sound is being removed
        await until { conversions.asked.count == 3 }
        gate.release()
        await until { isReady(clip) }
        #expect(clip.stamp.drawing?.lines.last == "Santa Monica, CA")
        try expectFits(clip, limit: 5_000_000)
        clip.setRemovesSound(false)
        await until { isReady(clip) }
        clip.restamp { _ = $0.setPlace(false) }
        #expect(!clip.blocksPosting && conversions.asked.count == 4, "the first clip, with the date alone")
        try expectFits(clip, limit: 5_000_000)
        clip.restamp { _ = $0.setPlace(true) }
        #expect(!clip.blocksPosting && conversions.asked.count == 4)
        try expectFits(clip, limit: 5_000_000)
    }

    @Test func theFilesGoWithTheClipButNotTheOneUploading() async throws {
        let conversions = Conversions(), gate = Gate()
        conversions.bytes = 1000
        var clip: PickedClip? = clip(conversions)
        clip?.fit(.assumed, blygTitle: "Sample")
        await until { clip.map(isReady) == true }
        let first = clip.flatMap(path)
        clip?.setRemovesSound(true)
        await until { clip.map(isReady) == true }
        var uploading = clip?.upload
        let second = clip.flatMap(path)
        #expect(first != second && exists(first) && exists(second))
        conversions.soundings = [] // these tests' own hold on the first
        conversions.gate = gate
        conversions.ignoresStopping = true
        clip?.restamp { $0.setOn(true) }
        await until { conversions.asked.count == 3 }
        clip?.cancel()
        #expect(!exists(first), "gone at once")
        gate.release()
        clip = nil
        for _ in 0..<50 { await Task.yield() }
        #expect(uploading != nil && exists(second))
        uploading = nil
        #expect(!exists(second))
    }

    @Test func theLongestUnusedFilesGoWhenTheyTakeTooMuchRoom() async throws {
        let conversions = Conversions()
        conversions.bytes = PickedClip.mostKept / 3
        let clip = clip(conversions, stamp: PhotoStamp(isOn: true, corner: .topLeft))
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        var paths = [path(clip)]
        for corner in [StampCorner.topRight, .bottomLeft] {
            clip.restamp { $0.setCorner(corner) }
            await until { isReady(clip) }
            paths.append(path(clip))
        }
        #expect(paths.allSatisfy(exists), "three fit")
        clip.restamp { $0.setCorner(.topLeft) } // used again, so the second is now the oldest
        #expect(isReady(clip))
        clip.restamp { $0.setCorner(.bottomRight) }
        await until { isReady(clip) }
        #expect(paths.map(exists) == [true, false, true])
        clip.restamp { $0.setCorner(.topRight) }
        #expect(clip.blocksPosting, "made again")
        await until { isReady(clip) }
        #expect(exists(path(clip)) && conversions.asked.count == 5)
        // One that takes more than all the room by itself is still there to post.
        conversions.bytes = PickedClip.mostKept + 1
        clip.restamp { $0.setOn(false) }
        await until { isReady(clip) }
        #expect(exists(path(clip)) && !paths.contains(where: exists))
    }

    @Test func aClipWhoseFileThePhoneClearedIsMadeAgain() async throws {
        let conversions = Conversions()
        conversions.bytes = 1000
        let clip = clip(conversions)
        clip.fit(.assumed, blygTitle: "Sample")
        await until { isReady(clip) }
        let first = try #require(clip.upload?.file)
        clip.setRemovesSound(true)
        await until { isReady(clip) }
        try FileManager.default.removeItem(at: first.url)
        clip.setRemovesSound(false)
        #expect(clip.blocksPosting)
        await until { isReady(clip) }
        #expect(exists(path(clip)) && clip.upload?.file != first)
    }

    // MARK: The date stamp

    @Test func theStampIsInTheClipItsStillAndItsDescriptionAndANewOneConvertsAgain() async throws {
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
        #expect(isReady(clip), "the clip from before the stamp")
        #expect(conversions.stamps == [nil, StampDrawing(lines: [line], corner: .bottomRight), StampDrawing(lines: [line], corner: .topLeft)])
        #expect(clip.upload?.poster == plainStill && clip.upload?.alt == "The pier")
        clip.restamp { $0.setCorner(.topRight) }
        #expect(isReady(clip), "with the stamp off its corner changes nothing")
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

    @Test func aVideoThatCantBeReadSaysSo() async throws {
        let clip = PickedClip(load: { _ in throw URLError(.cannotOpenFile) })
        await until { clip.status == .failed("Couldn't read that video.") }
        clip.fit(.assumed, blygTitle: "Sample")
        #expect(clip.status == .failed("Couldn't read that video."))
    }
}
