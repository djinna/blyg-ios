import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

// The Watch app compiles Shared/Posting too, and posts no clips.
#if os(iOS)

/// A video chosen for a post. It's converted as soon as it's picked and its blyg's limit is known, so a clip that's too
/// long says so before anything is written, and again when the blyg or its sound changes.
@Observable
final class PickedClip: Identifiable {
    enum Status: Equatable {
        /// How much has arrived, when it's being downloaded from iCloud.
        case reading(Double?)
        case converting
        case ready(PreparedClip)
        case failed(String)
    }

    nonisolated let id = UUID()
    /// The description as typed.
    var alt = ""
    private(set) var status = Status.reading(nil)
    private(set) var source: ClipSource?
    private(set) var stamp = DateStamp(metadata: PhotoMetadata())
    /// The frame shown in its row, stamped as the clip will be.
    private(set) var picture: Image?
    private(set) var removesSound = false

    /// The same frame as sent with it, when the blyg's Studio takes one.
    @ObservationIgnored private var still: Data?
    @ObservationIgnored private var limit: ClipLimit?
    @ObservationIgnored private var blygTitle = ""
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var converting: Task<Void, Never>?
    /// The last few conversions, so going back to an earlier corner, or to no stamp, is ready at once.
    @ObservationIgnored private var finished: [(wanted: Wanted, made: PreparedClip)] = []
    /// Made once a clip that can be stamped is ready, for the next stamp to start from.
    @ObservationIgnored private var shrinking: (size: ClipPrep.Size, copy: Task<SmallCopy?, Never>)?
    @ObservationIgnored private let shrink: (ClipSource, ClipPrep.Size) async throws -> SmallCopy?
    @ObservationIgnored private let convert: (ClipSource, Int, Bool, StampDrawing?) async throws -> PreparedClip
    @ObservationIgnored private let mute: (PreparedClip, Int) async throws -> PreparedClip?

    /// What a conversion was asked for. The same again gives the same file.
    private struct Wanted: Equatable {
        let maxBytes: Int
        let removesSound: Bool
        let stamp: StampDrawing?
    }

    /// `load` hands over the video as its own file, and tells how it's getting on if it can.
    init(load: @escaping (_ started: @escaping @Sendable (Progress) -> Void) async throws -> TemporaryFile, stamp: PhotoStamp = PhotoStamp(),
         convert: @escaping (ClipSource, Int, Bool, StampDrawing?) async throws -> PreparedClip = {
             try await ClipPrep.convert($0, maxBytes: $1, removingSound: $2, stamp: $3)
         }, shrink: @escaping (ClipSource, ClipPrep.Size) async throws -> SmallCopy? = { try await ClipPrep.small(of: $0, size: $1) },
         mute: @escaping (PreparedClip, Int) async throws -> PreparedClip? = { try await ClipPrep.withoutSound($0, maxBytes: $1) }) {
        self.mute = mute
        self.shrink = shrink
        self.convert = convert
        reading = Task {
            var arrived = false
            do {
                let file = try await load { progress in Task { @MainActor in self.follow(progress) } }
                arrived = true
                let source = try await ClipPrep.inspect(file)
                guard !Task.isCancelled else { return }
                self.source = source
                self.stamp = DateStamp(metadata: source.metadata, choice: stamp)
                drawStill()
                refit()
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(arrived ? "Couldn't read that video." : Self.neverCame)
            }
        }
    }

    var blocksPosting: Bool {
        if case .ready = status { return stamp.isFindingPlace }
        return true
    }

    private var hasFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    var upload: MediaUpload? {
        guard case .ready(let made) = status else { return nil }
        return .clip(made.file, alt: stamp.description(typed: alt), poster: poster)
    }

    private var poster: Data? {
        guard case .bytes(_, takesPoster: true) = limit else { return nil }
        return still
    }

    /// The blyg it's going to and what that takes; nil while its Studio is being asked. A clip made for another limit is
    /// made again, so one shrunk for a small blyg goes sharp to a larger one.
    func fit(_ limit: ClipLimit?, blygTitle: String) {
        let same = limit != nil && limit == self.limit
        self.limit = limit
        self.blygTitle = blygTitle
        if same, !hasFailed { return } // what it says when it failed names the blyg
        refit()
    }

    func setRemovesSound(_ on: Bool) {
        guard on != removesSound else { return }
        removesSound = on
        refit()
    }

    /// The stamp is part of the picture, so another stamp means converting again.
    func restamp(_ change: (inout DateStamp) -> Void) {
        let before = stamp.drawing
        change(&stamp)
        guard stamp.drawing != before else { return }
        drawStill()
        refit()
    }

    private func drawStill() {
        guard let plain = source?.still else { return }
        let stamped = stamp.drawing?.draw(on: plain) ?? plain
        picture = Image(uiImage: stamped)
        still = ClipPrep.poster(stamped)
    }

    /// Stops whatever is under way: the clip was removed, or its draft closed.
    func cancel() {
        stamp.withdrawLookup()
        reading?.cancel()
        converting?.cancel()
        shrinking?.copy.cancel()
    }

    private func follow(_ progress: Progress) {
        Task { [weak self] in
            while !progress.isFinished {
                guard let self, case .reading = status else { return }
                guard reading?.isCancelled != true else { progress.cancel(); return }
                let done = progress.fractionCompleted
                if done > 0, done < 1 { status = .reading(done) }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func refit() {
        let previous = converting
        previous?.cancel()
        if let why = limit?.refusal(blygTitle: blygTitle) {
            status = .failed(why)
            return
        }
        guard let source else { return } // still being read, or never could be
        status = .converting
        guard case .bytes(let most, _) = limit else { return }
        // Studio counts the still with the clip.
        let wanted = Wanted(maxBytes: most - (poster?.count ?? 0), removesSound: removesSound, stamp: stamp.drawing)
        if let made = finished.first(where: { $0.wanted == wanted })?.made {
            status = .ready(made)
            return
        }
        let size = ClipPrep.size(seconds: source.seconds, maxBytes: wanted.maxBytes, hasSound: source.hasSound && !wanted.removesSound)
        let small = shrinking
        if let small, small.size != size {
            small.copy.cancel()
            shrinking = nil
        }
        converting = Task {
            // A cancelled conversion takes a moment to stop, and the share sheet hasn't the memory for two. A small copy of
            // the right size is worth the wait for its end; one of another size has been cancelled.
            await previous?.value
            let muted = await withoutSound(wanted, size: size)
            let copy = muted == nil ? await small?.copy.value : nil
            guard !Task.isCancelled else { return }
            var source = source
            source.small = copy.flatMap { $0.size == size ? $0 : nil }
            let next: Status
            do {
                let made = if let muted { muted } else { try await convert(source, wanted.maxBytes, wanted.removesSound, wanted.stamp) }
                finished = finished.suffix(3) + [(wanted, made)]
                next = .ready(made)
            } catch ClipPrep.Failure.tooLong(let fits) {
                next = .failed("This video is too long for \(blygTitle): about \(Self.roughly(fits)) fit. Trim it in Photos and add it again.")
            } catch ClipPrep.Failure.keptLocation {
                next = .failed("Couldn't remove where this video was filmed, so it can't be posted.")
            } catch {
                next = .failed("Couldn't convert that video.")
            }
            guard !Task.isCancelled else { return }
            status = next
            if case .ready = next, stamp.isPossible, shrinking == nil, let size { shrinkForLater(size) }
        }
    }

    /// The same clip already made with its sound has the picture wanted, so that's copied. It's so little work that it needn't
    /// wait for the small copy. Nil when there's none, or it can't be copied, or there's room for a larger size without the sound.
    private func withoutSound(_ wanted: Wanted, size: ClipPrep.Size?) async -> PreparedClip? {
        let withSound = Wanted(maxBytes: wanted.maxBytes, removesSound: false, stamp: wanted.stamp)
        guard wanted.removesSound, !Task.isCancelled, let made = finished.first(where: { $0.wanted == withSound })?.made, made.size == size else { return nil }
        return try? await mute(made, wanted.maxBytes)
    }

    private func shrinkForLater(_ size: ClipPrep.Size) {
        guard let source else { return }
        // Without one, the next stamp starts from the original.
        shrinking = (size, Task { [shrink] in try? await shrink(source, size) })
    }

    /// Photos doesn't say why it handed nothing over; a video kept in iCloud, with no connection, is the likely reason.
    nonisolated static let neverCame = "Couldn't get that video. If it's in iCloud, check your connection, then remove it here and add it again."

    /// Rounded down, so what it says does fit.
    nonisolated static func roughly(_ seconds: Double) -> String {
        if seconds >= 120 { return "\(Int(seconds / 60)) minutes" }
        let whole = max(1, Int(seconds))
        let rounded = whole >= 10 ? whole / 5 * 5 : whole
        return rounded == 1 ? "1 second" : "\(rounded) seconds"
    }
}

/// A photo or a clip in a post being written, in the order they were added.
enum Attachment: Identifiable {
    case photo(PickedPhoto)
    case clip(PickedClip)

    var id: UUID {
        switch self {
        case .photo(let photo): photo.id
        case .clip(let clip): clip.id
        }
    }

    var photo: PickedPhoto? {
        if case .photo(let photo) = self { return photo }
        return nil
    }

    var clip: PickedClip? {
        if case .clip(let clip) = self { return clip }
        return nil
    }

    var stamp: DateStamp {
        switch self {
        case .photo(let photo): photo.stamp
        case .clip(let clip): clip.stamp
        }
    }

    mutating func restamp(_ change: (inout DateStamp) -> Void) {
        switch self {
        case .photo(var photo):
            photo.restamp(change)
            self = .photo(photo)
        case .clip(let clip): clip.restamp(change)
        }
    }

    var blocksPosting: Bool {
        switch self {
        case .photo(let photo): photo.blocksPosting
        case .clip(let clip): clip.blocksPosting
        }
    }

    var upload: MediaUpload? {
        switch self {
        case .photo(let photo): photo.upload
        case .clip(let clip): clip.upload
        }
    }

    /// Stops a place lookup or a conversion nobody is waiting for any more.
    mutating func cancel() {
        switch self {
        case .photo: restamp { $0.withdrawLookup() }
        case .clip(let clip): clip.cancel()
        }
    }
}

extension [Attachment] {
    var photos: [PickedPhoto] { compactMap(\.photo) }
    var clips: [PickedClip] { compactMap(\.clip) }

    /// "Photo", "Photos", "Video", "Videos" or "Photos and videos".
    var title: String {
        switch (photos.count, clips.count) {
        case (0...1, 0): "Photo"
        case (_, 0): "Photos"
        case (0, 1): "Video"
        case (0, _): "Videos"
        default: "Photos and videos"
        }
    }
}

/// What decides when to ask a blyg which clips it takes: only with clips, and again for another blyg or clip.
struct ClipProbe: Hashable {
    var target: URL?
    var clips: [UUID]
}

/// A video as the photo picker hands it over: the file is only lent, so it's copied.
nonisolated struct PickedMovie: Transferable {
    let file: TemporaryFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedMovie(file: try TemporaryFile(copying: $0.file)) }
    }
}
#endif
