import Foundation
import os

/// What the model needs from the saved file. `LibraryStore` is the real one; tests wrap it to count and hold saves.
nonisolated protocol LibraryPersisting: Sendable {
    func load() -> (Library, LibraryStore.LoadOutcome)
    /// Returns once the library is on disk. It can mean encoding and writing the whole of it, slow for a big one, and it
    /// blocks: never call it on the main actor.
    func save(_ library: Library) throws
}

/// Saves the library as JSON in Application Support, atomically, keeping the last good copy.
/// A file that won't decode is set aside, never overwritten, and the backup is loaded instead (ios.md: Data).
///
/// Most saves only add what a refresh brought. Those write that alone, to a small file beside library.json
/// (`LibraryChanges`), and everything else is written whole, as is a library.json that's a day old. Every file has a second
/// copy, and is only ever replaced by a whole new one, so any one of them can be lost, and a save cut short at any point,
/// without losing a save that returned.
nonisolated struct LibraryStore: LibraryPersisting {
    let directory: URL

    var fileURL: URL { directory.appending(path: "library.json") }
    var backupURL: URL { directory.appending(path: "library.backup.json") }
    var changesURL: URL { directory.appending(path: "library.changes") }
    var backupChangesURL: URL { directory.appending(path: "library.backup.changes") }
    /// The most the changes may take, in bytes: they're read as the app opens, on the main actor.
    var changesLimit = 128 * 1024
    /// Where problems go: the log, except in tests.
    var report: @Sendable (String) -> Void = { Log.store.error("\($0, privacy: .public)") }

    /// library.json as this process last read or wrote it, by folder: what a save's changes are measured from. The lock is
    /// also what lets only one store at a time use the files.
    private static let known = OSAllocatedUnfairLock<[URL: OnDisk]>(initialState: [:])

    private struct OnDisk {
        var library: Library
        var saveID: String
        var file: FileStamp?
        var backup: FileStamp?
        /// Whether the backup is known to be the same file. Not after a launch, until the first save has read both.
        var isBackedUp: Bool
    }

    static func appSupport() -> LibraryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Stays "Blyg" after the rename to Blyglet: changing it would orphan every saved library.
        return LibraryStore(directory: base.appending(path: "Blyg", directoryHint: .isDirectory))
    }

    #if DEBUG
    /// One in a temporary folder whose files can't be read (`LaunchFlags.unreadableLibrary`).
    static func damaged() -> LibraryStore {
        let store = LibraryStore(directory: FileManager.default.temporaryDirectory.appending(path: "damaged \(UUID().uuidString)"))
        try? FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        for url in [store.fileURL, store.backupURL] { try? Data("damaged".utf8).write(to: url) }
        return store
    }
    #endif

    enum LoadOutcome: Equatable {
        case loaded, empty, recoveredFromBackup, unreadable

        /// What the feed says when the saved library didn't load as it was saved.
        var notice: String? {
            switch self {
            case .loaded, .empty: nil
            case .recoveredFromBackup: "Your saved copy couldn't be read, so Blyglet loaded its backup."
            case .unreadable: "The blygs saved on this phone couldn't be read, and neither could their backup. Add them again to read them. Nothing on your own blyg has changed."
            }
        }
    }

    func load() -> (Library, LoadOutcome) {
        Self.known.withLock { known in
            known[directory] = nil
            let file = FileStamp(fileURL), backup = FileStamp(backupURL)
            if let found = read(fileURL) {
                if let saveID = found.saveID {
                    known[directory] = OnDisk(library: found.library, saveID: saveID, file: file, backup: backup, isBackedUp: false)
                }
                return (withChanges(found), .loaded)
            }
            if file != nil { setAside(fileURL) }
            if let found = read(backupURL) {
                report("library.json missing or unreadable; loaded the backup")
                return (withChanges(found), .recoveredFromBackup)
            }
            // A backup alone, unreadable: the first file was set aside at an earlier launch, and nothing has been saved since.
            guard file != nil || backup != nil else { return (Library(), .empty) }
            report("library.json and its backup are unreadable; starting empty")
            return (Library(), .unreadable)
        }
    }

    func save(_ library: Library) throws {
        try Self.known.withLock { known in
            if let was = known[directory], let written = was.file?.modified, abs(written.timeIntervalSinceNow) < 86_400,
               was.file == FileStamp(fileURL), was.backup == FileStamp(backupURL), let changes = changes(from: was, to: library),
               was.isBackedUp || FileManager.default.contentsEqual(atPath: path(fileURL), andPath: path(backupURL)) {
                known[directory]?.isBackedUp = true
                return try write(changes, to: backupChangesURL, changesURL)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let saveID = UUID().uuidString
            let data = try Self.encoder().encode(File(library: library, saveID: saveID))
            // Good files are only replaced by one that can be read.
            guard decode(data) != nil else { throw CocoaError(.coderInvalidValue) }
            // Closed between the two, library.json and its changes are still as they were.
            try write(data, to: backupURL, fileURL)
            for url in [changesURL, backupChangesURL] { try? FileManager.default.removeItem(at: url) } // they're in it now
            known[directory] = OnDisk(library: library, saveID: saveID, file: FileStamp(fileURL), backup: FileStamp(backupURL), isBackedUp: true)
        }
    }

    /// The changes file for a save that only adds to what's in library.json. Nil when everything has to be written, also when
    /// what the file says, added to library.json, isn't exactly this library.
    private func changes(from was: OnDisk, to library: Library) -> Data? {
        guard let changes = LibraryChanges(from: was.library, to: library, base: was.saveID) else { return nil }
        guard let data = try? changes.data(), changes.applied(to: was.library) == library,
              (try? LibraryChanges(data, for: was.saveID)?.data()) == data else {
            report("library.changes would be wrong; writing everything")
            return nil
        }
        return data.count <= changesLimit ? data : nil
    }

    private func write(_ data: Data, to urls: URL...) throws {
        for url in urls { try data.write(to: url, options: [.atomic]) }
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// library.json: the library, and which write of it this is, which builds from before `LibraryChanges` pass over.
    private struct File: Codable {
        var library: Library
        /// Nil in a file from one of those builds.
        var saveID: String?

        private enum Added: String, CodingKey { case saveID }

        init(library: Library, saveID: String) {
            self.library = library
            self.saveID = saveID
        }

        init(from decoder: Decoder) throws {
            library = try Library(from: decoder)
            saveID = try decoder.container(keyedBy: Added.self).decodeIfPresent(String.self, forKey: .saveID)
        }

        func encode(to encoder: Encoder) throws {
            try library.encode(to: encoder)
            var added = encoder.container(keyedBy: Added.self)
            try added.encodeIfPresent(saveID, forKey: .saveID)
        }
    }

    private func read(_ url: URL) -> File? {
        (try? Data(contentsOf: url)).flatMap(decode)
    }

    private func decode(_ data: Data) -> File? {
        guard let file = try? Self.decoder().decode(File.self, from: data), file.library.version <= Library.currentVersion else { return nil }
        return file
    }

    /// The library of a file, with the changes that belong to it, from whichever of their two copies is good.
    private func withChanges(_ file: File) -> Library {
        var sizes: [Int] = []
        for url in [changesURL, backupChangesURL] where FileStamp(url) != nil {
            let data = (try? Data(contentsOf: url)) ?? Data()
            if let saveID = file.saveID, let library = LibraryChanges(data, for: saveID)?.applied(to: file.library) { return library }
            sizes.append(data.count)
        }
        if let size = sizes.max() {
            report("library.changes (\(size) bytes) is damaged, or goes with another library.json; loaded without it")
        }
        return file.library
    }

    private func path(_ url: URL) -> String { url.path(percentEncoded: false) }

    private func setAside(_ url: URL) {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let aside = directory.appending(path: "library.unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: aside)
    }
}

/// Tells a file from any other, and from itself once changed, without reading it. Nil when there's no file.
private nonisolated struct FileStamp: Equatable {
    private var inode: UInt64
    private var size: Int64
    private var written: [Int]
    /// Moves with every change to the file, also one that puts the modification date back.
    private var changed: [Int]

    var modified: Date { Date(timeIntervalSince1970: Double(written[0])) }

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else { return nil }
        inode = info.st_ino
        size = info.st_size
        written = [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
        changed = [info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
    }
}
