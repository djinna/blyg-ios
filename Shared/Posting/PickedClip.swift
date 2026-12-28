import AVFoundation
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

// The Watch app compiles Shared/Posting too, and posts no clips.
#if os(iOS)

/// A video chosen for a post. It's converted as soon as it's picked and its blyg's limit is known, so a clip that's too
/// long says so before anything is written, and again when the blyg, its sound or its stamp changes. What it was made into
/// before is kept while it's in the draft, so changing back is immediate.
@Observable
final class PickedClip: Identifiable {
    enum Status: Equatable {
        /// How much has arrived, when it's being downloaded from iCloud.
        case reading(Double?)
        case converting
        case ready(PreparedClip)
        case failed(String)
    }

    /// Everything that decides how the same video comes out.
    private struct Making: Equatable {
        /// The blyg's limit less the still, whose size changes with the stamp.
        let maxBytes: Int
        var removesSound: Bool
        let stamp: StampDrawing?
    }

    /// The most room the kept files of one clip may take. At Studio's highest limit that's still a clip with and without sound.
    nonisolated static let mostKept = 100 * ClipLimit.megabyte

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
    /// What it has been made into, the last used at the end. A file goes with its place here, unless it's showing or uploading.
    @ObservationIgnored private var finished: [(making: Making, clip: PreparedClip)] = []
    @ObservationIgnored private let convert: Convert

    /// The video, the most bytes, whether to remove the sound, the stamp, and the same clip already made with its sound.
    typealias Convert = (ClipSource, Int, Bool, StampDrawing?, PreparedClip?) async throws -> PreparedClip

    /// `load` hands over the video as its own file, and tells how it's getting on if it can.
    init(load: @escaping (_ started: @escaping @Sendable (Progress) -> Void) async throws -> TemporaryFile, stamp: PhotoStamp = PhotoStamp(),
         convert: @escaping Convert = {
             try await ClipPrep.convert($0, maxBytes: $1, removingSound: $2, stamp: $3, sounding: $4)
         }) {
        self.convert = convert
        reading = Task {
            do {
                let file = try await load { progress in Task { @MainActor in self.follow(progress) } }
                let source = try await ClipPrep.inspect(file)
                guard !Task.isCancelled else { return }
                self.source = source
                self.stamp = DateStamp(metadata: source.metadata, choice: stamp)
                drawStill()
                refit()
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed("Couldn't read that video.")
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

    /// The stamp is part of the picture, so a stamp it hasn't had means converting again.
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

    /// Stops whatever is under way and lets go of the kept files: the clip was removed, or its draft closed.
    func cancel() {
        finished = []
        stamp.withdrawLookup()
        reading?.cancel()
        converting?.cancel()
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
        converting?.cancel()
        if let why = limit?.refusal(blygTitle: blygTitle) {
            status = .failed(why)
            return
        }
        guard let source else { return } // still being read, or never could be
        status = .converting
        guard case .bytes(let most, _) = limit else { return }
        // Studio counts the still with the clip.
        let making = Making(maxBytes: most - (poster?.count ?? 0), removesSound: removesSound, stamp: stamp.drawing)
        if let made = kept(making) {
            status = .ready(made)
            return
        }
        converting = Task {
            let next: Status
            do {
                let made = try await make(source, making)
                guard !Task.isCancelled else { return }
                keep(made, as: making)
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
        }
    }

    /// When the phone has no room for the new clip, the kept ones go and it's tried once more.
    private func make(_ source: ClipSource, _ making: Making) async throws -> PreparedClip {
        var withSound = making
        withSound.removesSound = false
        var sounding = making.removesSound ? kept(withSound) : nil
        do {
            return try await convert(source, making.maxBytes, making.removesSound, making.stamp, sounding)
        } catch let error as AVError where error.code == .diskFull && !finished.isEmpty {
            try Task.checkCancellation() // another conversion is under way, or none is wanted
            finished = []
            sounding = nil
            return try await convert(source, making.maxBytes, making.removesSound, making.stamp, nil)
        }
    }

    /// A clip made this way before, if its file is still there: the phone may clear temporary files.
    private func kept(_ making: Making) -> PreparedClip? {
        guard let index = finished.firstIndex(where: { $0.making == making }) else { return nil }
        let found = finished.remove(at: index)
        guard found.clip.file.byteCount > 0 else { return nil }
        finished.append(found)
        return found.clip
    }

    private func keep(_ made: PreparedClip, as making: Making) {
        finished.append((making, made))
        var room = finished.reduce(0) { $0 + $1.clip.file.byteCount }
        while room > Self.mostKept, finished.count > 1 { room -= finished.removeFirst().clip.file.byteCount }
    }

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
