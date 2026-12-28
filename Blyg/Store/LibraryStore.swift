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
/// Most saves only add what a refresh brought, so they're appended to a journal beside library.json (`LibraryJournal`)
/// instead of writing everything again. library.json is written whole when anything else changed, when a post or its
/// content was taken away or edited, and when the journal is full or library.json a day old. That bounds what reading the journal
/// adds to a launch, and what a build from before it, which reads only library.json, doesn't see until it refreshes.
nonisolated struct LibraryStore: LibraryPersisting {
    let directory: URL
    /// The most the journal holds, in bytes: it's read as the app opens, on the main actor.
    var journalLimit = 128 * 1024
    /// How old library.json may be for a save to go into the journal.
    var maxAge: TimeInterval = 86_400

    var fileURL: URL { directory.appending(path: "library.json") }
    var journalURL: URL { directory.appending(path: "library.changes") }
    var backupURL: URL { directory.appending(path: "library.backup.json") }
    /// The changes that go with the backup: together they're the library before library.json was last written whole.
    var backupJournalURL: URL { directory.appending(path: "library.backup.changes") }

    /// What this store last read or wrote. Nil until then, and while library.json is an older build's or unreadable:
    /// the next save then writes everything.
    private let onDisk = OSAllocatedUnfairLock<OnDisk?>(initialState: nil)

    /// One reads or writes at a time, whichever store it is: another one's write between a store's own and its look at the
    /// file it left would be taken for its own, and what it then adds to the journal would never be read.
    private static let files = OSAllocatedUnfairLock()

    private struct OnDisk: Sendable {
        var library: Library
        var saveID: String
        /// Where the journal's last whole save ends. 0: it has none for this library.json.
        var length: Int
        var rewriteNext: Bool
        var file: FileStamp
        /// Nil when there's no journal.
        var journal: FileStamp?
    }

    static func appSupport() -> LibraryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Stays "Blyg" after the rename to Blyglet: changing it would orphan every saved library.
        return LibraryStore(directory: base.appending(path: "Blyg", directoryHint: .isDirectory))
    }

    enum LoadOutcome: Equatable {
        case loaded, empty, recoveredFromBackup, unreadable
    }

    func load() -> (Library, LoadOutcome) {
        Self.files.lock()
        defer { Self.files.unlock() }
        return onDisk.withLock { onDisk in
            onDisk = nil
            let file = FileStamp(fileURL), journal = FileStamp(journalURL)
            guard let file else {
                if let backup = read(backupURL, backupJournalURL) { return (backup.library, .recoveredFromBackup) }
                return (Library(), .empty)
            }
            if let found = read(fileURL, journalURL) {
                if found.journalDamaged { Log.store.error("library.changes is damaged; loaded what comes before that") }
                if let saveID = found.saveID {
                    // Writing everything is also what makes a missing backup, and starts a new journal after a damaged one.
                    onDisk = OnDisk(library: found.library, saveID: saveID, length: found.length,
                                    rewriteNext: found.rewriteNext || found.journalDamaged || FileStamp(backupURL) == nil,
                                    file: file, journal: journal)
                }
                return (found.library, .loaded)
            }
            setAside(fileURL, journalURL)
            if let backup = read(backupURL, backupJournalURL) {
                Log.store.error("library.json unreadable; loaded the backup")
                return (backup.library, .recoveredFromBackup)
            }
            Log.store.error("library.json and its backup are unreadable; starting empty")
            return (Library(), .unreadable)
        }
    }

    func save(_ library: Library) throws {
        Self.files.lock()
        defer { Self.files.unlock() }
        try onDisk.withLock { onDisk in
            // Only what's certain to be on disk still can be added to: not after a write that failed, or anyone else's.
            let known = onDisk.flatMap { $0.file == FileStamp(fileURL) && $0.journal == FileStamp(journalURL) ? $0 : nil }
            let changes = known.flatMap { LibraryJournal.Changes(from: $0.library, to: library) }
            if let changes, let was = known, !was.rewriteNext, abs(was.file.modified.timeIntervalSinceNow) < maxAge {
                if changes.isEmpty { return }
                let lines = try LibraryJournal.lines(for: changes, base: was.saveID, first: was.length == 0)
                if was.length + lines.count <= journalLimit {
                    try append(lines, at: was.length)
                    onDisk?.library = library
                    onDisk?.length += lines.count
                    onDisk?.journal = FileStamp(journalURL)
                    return
                }
            }
            onDisk = try rewrite(library, onlyAdds: changes != nil)
            // A damaged journal set aside may hold what was just taken away.
            if known != nil, changes == nil { removeJournalsSetAside() }
        }
    }

    /// Writes library.json whole and starts a new journal. Killed at any point, what loads is the library from before with
    /// its own journal, or this one: the old journal names the old library.json, so it's never read with the new.
    /// `onlyAdds`: nothing was taken away, and nothing changed but what refreshes bring.
    private func rewrite(_ library: Library, onlyAdds: Bool) throws -> OnDisk? {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        // The current file becomes the backup only if it's good, so a bad write can't replace the last good copy.
        // Only this much of it is held on to: a second whole library would double the memory a save takes.
        let old = read(fileURL, journalURL).map { (length: $0.length, journalDamaged: $0.journalDamaged) }
        // Unless this only adds posts, the backup is about to hold what was just taken away, or lack what was just
        // followed. The next save, whatever it brings, then writes everything too, and with that the backup has caught up.
        let saveID = UUID().uuidString, rewriteNext = !onlyAdds || old == nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(File(library: library, saveID: saveID, rewriteNext: rewriteNext ? true : nil))
        var backedUp = old != nil
        if let old {
            _ = try? fm.removeItem(at: backupURL)
            _ = try? fm.removeItem(at: backupJournalURL)
            do {
                // Copied, not moved: library.json needs its journal until it's replaced. The journal first, so a backup
                // that's there has all its changes.
                if old.length > 0 { try fm.copyItem(at: journalURL, to: backupJournalURL) }
                try fm.copyItem(at: fileURL, to: backupURL)
            } catch { backedUp = false }
        }
        try data.write(to: fileURL, options: [.atomic])
        if old?.journalDamaged == true { setAside(journalURL) } else { _ = try? fm.removeItem(at: journalURL) }
        return FileStamp(fileURL).map {
            OnDisk(library: library, saveID: saveID, length: 0, rewriteNext: rewriteNext || !backedUp,
                   file: $0, journal: FileStamp(journalURL))
        }
    }

    /// Returns once the lines are on disk. What's in the journal after `length` is a save cut short, or belongs to an
    /// older library.json, and is dropped first.
    private func append(_ lines: Data, at length: Int) throws {
        let fm = FileManager.default
        if FileStamp(journalURL) == nil {
            // Protected as library.json is, whatever that is set to.
            let like = try fm.attributesOfItem(atPath: fileURL.path(percentEncoded: false))
            let attributes = like.filter { $0.key == .protectionKey || $0.key == .posixPermissions }
            guard fm.createFile(atPath: journalURL.path(percentEncoded: false), contents: nil, attributes: attributes) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let journal = try FileHandle(forWritingTo: journalURL)
        defer { try? journal.close() }
        do {
            try journal.truncate(atOffset: UInt64(length))
            try journal.write(contentsOf: lines)
            try journal.synchronize()
        } catch {
            try? journal.truncate(atOffset: UInt64(length))
            throw error
        }
    }

    /// library.json: the library as every build writes it, and two members older builds pass over, and drop when they save.
    private struct File: Codable {
        var library: Library
        /// New at each write, so a journal can say which file it goes with. Nil in a file from a build without journals.
        var saveID: String?
        /// The backup still has to catch up with this file (see `rewrite`).
        var rewriteNext: Bool?

        private enum Added: String, CodingKey { case saveID, rewriteNext }

        init(library: Library, saveID: String, rewriteNext: Bool?) {
            self.library = library
            self.saveID = saveID
            self.rewriteNext = rewriteNext
        }

        init(from decoder: Decoder) throws {
            library = try Library(from: decoder)
            let added = try decoder.container(keyedBy: Added.self)
            saveID = try added.decodeIfPresent(String.self, forKey: .saveID)
            rewriteNext = try added.decodeIfPresent(Bool.self, forKey: .rewriteNext)
        }

        func encode(to encoder: Encoder) throws {
            try library.encode(to: encoder)
            var added = encoder.container(keyedBy: Added.self)
            try added.encodeIfPresent(saveID, forKey: .saveID)
            try added.encodeIfPresent(rewriteNext, forKey: .rewriteNext)
        }
    }

    private struct Found {
        var library: Library
        var saveID: String?
        var rewriteNext = false
        var length = 0
        var journalDamaged = false
    }

    /// A library file with its journal's changes, if the file is good. The journal may be missing or another file's.
    private func read(_ url: URL, _ journalURL: URL) -> Found? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(File.self, from: data), file.library.version <= Library.currentVersion else { return nil }
        var found = Found(library: file.library, saveID: file.saveID, rewriteNext: file.rewriteNext ?? false)
        guard let saveID = file.saveID, FileStamp(journalURL) != nil else { return found }
        guard let journal = try? Data(contentsOf: journalURL) else {
            found.journalDamaged = true
            return found
        }
        (found.length, found.journalDamaged) = LibraryJournal.replay(journal, base: saveID, onto: &found.library)
        return found
    }

    private func setAside(_ urls: URL...) {
        let stamp = Int(Date.now.timeIntervalSince1970)
        for url in urls {
            let aside = directory.appending(path: "library.unreadable-\(stamp).\(url.pathExtension)")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
    }

    private func removeJournalsSetAside() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix("library.unreadable-") && url.pathExtension == journalURL.pathExtension {
            try? fm.removeItem(at: url)
        }
    }
}

/// Tells a file from any other, and from itself once changed, without reading it. Nil when there's no file.
private nonisolated struct FileStamp: Equatable, Sendable {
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
