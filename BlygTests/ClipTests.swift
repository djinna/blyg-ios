import AVFoundation
import Synchronization
import Testing
@testable import Blyg

/// Video clips in a post: the conversion Jenna chose on 2026-12-27 (shrink to fit the blyg's limit, trim in Photos past
/// about a minute, "Remove sound"), and what Studio 0.81.0 to 0.86.0 takes. The clips are generated, with a location in
/// the places an iPhone puts one.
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
        let poster = try #require(source.poster)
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
        var gate: Gate?
    }

    private func clip(_ conversions: Conversions, seconds: Double = 1) -> PickedClip {
        PickedClip(load: { _ in try await SeededClip.make(seconds: seconds) }, convert: { source, maxBytes, removingSound in
            conversions.asked.append((maxBytes, removingSound))
            await conversions.gate?.wait()
            try Task.checkCancellation()
            if source.seconds > 1.5 { throw ClipPrep.Failure.tooLong(fits: 61) }
            return PreparedClip(file: source.file, seconds: source.seconds, lines: 720)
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
