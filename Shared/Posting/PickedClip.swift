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
    /// The frame shown in its row.
    private(set) var picture: Image?
    private(set) var removesSound = false

    @ObservationIgnored private var limit: ClipLimit?
    @ObservationIgnored private var blygTitle = ""
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var converting: Task<Void, Never>?
    @ObservationIgnored private let convert: (ClipSource, Int, Bool) async throws -> PreparedClip

    /// `load` hands over the video as its own file, and tells how it's getting on if it can.
    init(load: @escaping (_ started: @escaping @Sendable (Progress) -> Void) async throws -> TemporaryFile,
         convert: @escaping (ClipSource, Int, Bool) async throws -> PreparedClip = { try await ClipPrep.convert($0, maxBytes: $1, removingSound: $2) }) {
        self.convert = convert
        reading = Task {
            do {
                let file = try await load { progress in Task { @MainActor in self.follow(progress) } }
                let source = try await ClipPrep.inspect(file)
                guard !Task.isCancelled else { return }
                self.source = source
                picture = source.poster.flatMap(UIImage.init(data:)).map { Image(uiImage: $0) }
                refit()
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed("Couldn't read that video.")
            }
        }
    }

    var blocksPosting: Bool {
        if case .ready = status { return false }
        return true
    }

    private var hasFailed: Bool {
        if case .failed = status { return true }
        return false
    }

    var upload: MediaUpload? {
        guard case .ready(let made) = status else { return nil }
        return .clip(made.file, alt: alt, poster: poster)
    }

    /// The still sent with it, when the blyg's Studio takes one.
    private var poster: Data? {
        guard case .bytes(_, takesPoster: true) = limit else { return nil }
        return source?.poster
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

    /// Stops whatever is under way: the clip was removed, or its draft closed.
    func cancel() {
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
        let maxBytes = most - (poster?.count ?? 0), removesSound = removesSound
        converting = Task {
            let next: Status
            do {
                next = .ready(try await convert(source, maxBytes, removesSound))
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
        case .photo(var photo):
            photo.withdrawLookup()
            self = .photo(photo)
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
