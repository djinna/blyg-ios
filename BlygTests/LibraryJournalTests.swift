import Foundation
import Testing
@testable import Blyg

/// `LibraryStore` saves what a refresh brought in library.changes, beside library.json. This is the only copy of what a
/// person follows, so: a save that returned is never lost, whatever happens to the files, and what's taken away goes.
@Suite("Saving what changed")
struct LibraryJournalTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000) // a whole second, which is what the file keeps

    private func store(journalLimit: Int = 128 * 1024) -> LibraryStore {
        LibraryStore(directory: .temporaryDirectory.appending(path: "blyg tests \(UUID().uuidString)"), journalLimit: journalLimit)
    }

    /// Another launch of the app: a store that remembers nothing.
    private func relaunched(_ store: LibraryStore) -> LibraryStore {
        LibraryStore(directory: store.directory, journalLimit: store.journalLimit, maxAge: store.maxAge)
    }

    private func item(_ id: String, _ text: String, version: Int = 1) -> SavedItem {
        let document = ItemDocument(id: id, kind: "fragment", version: version, created: "2026-12-01T00:00:00Z",
                                    updated: "2026-12-01T00:00:00Z", contentHTML: "<p>\(text)\nsaid \"so\" – é</p>", media: [], changelog: [])
        return SavedItem(id: id, kind: "fragment", version: version, versionSeenAt: start, document: document)
    }

    private func library(blygs: Int = 3) -> Library {
        Library(blygs: (0..<blygs).map { n in
            var blyg = SavedBlyg(origin: URL(string: "https://b\(n).example/")!, manifest: Manifest(blyg: "0.4", title: "Sample \(n)"), addedAt: start)
            blyg.items = ["old": item("old", "old post of \(n)")]
            return blyg
        })
    }

    /// What a refresh does: a new post on two blygs, and the time on all of them.
    private func refresh(_ library: inout Library, _ n: Int) {
        for place in library.blygs.indices { library.blygs[place].lastRefresh = start.addingTimeInterval(Double(n)) }
        for place in 0..<2 { library.blygs[place].items["new\(n)"] = item("new\(n)", "post \(n) of \(place)") }
    }

    /// A store whose next save can go in the journal: it has been saved to before, so there's a backup.
    private func settled(_ library: Library, journalLimit: Int = 128 * 1024) throws -> LibraryStore {
        let store = store(journalLimit: journalLimit)
        try store.save(library)
        try store.save(library)
        #expect(!exists(store.journalURL))
        return store
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    private func files(_ store: LibraryStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.directory.path(percentEncoded: false)).sorted()
    }

    /// The files of the store that have this text in them.
    private func files(_ store: LibraryStore, with text: String) throws -> [String] {
        try files(store).filter { try Data(contentsOf: store.directory.appending(path: $0)).range(of: Data(text.utf8)) != nil }
    }

    /// library.json as a build from before the journal reads it, which knows nothing of the rest.
    private func asAnOlderBuildReads(_ url: URL) throws -> Library {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Library.self, from: Data(contentsOf: url))
    }

    private func saveAsAnOlderBuild(_ library: Library, to store: LibraryStore) throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(library).write(to: store.fileURL, options: [.atomic])
    }

    /// A journal of six saves: the library after each, and where each ends in it. The first is the library.json alone.
    private func sixSaves() throws -> (store: LibraryStore, states: [Library], ends: [Int], journal: Data) {
        var library = library()
        let store = try settled(library)
        var states = [library], ends = [0]
        for n in 1...6 {
            refresh(&library, n)
            if n == 3 { library.blygs[2].lastError = "Couldn't reach it" }
            // A post whose content only comes later.
            if n == 3 { library.blygs[1].items["late"] = SavedItem(id: "late", kind: "fragment", version: 1, versionSeenAt: start, document: nil) }
            if n == 5 { library.blygs[1].items["late"] = item("late", "here now") }
            try store.save(library)
            states.append(library)
            ends.append(try Data(contentsOf: store.journalURL).count)
        }
        return (store, states, ends, try Data(contentsOf: store.journalURL))
    }

    // MARK: What's written

    @Test func aRefreshIsAddedToTheJournalAndTheRestIsntWritten() async throws {
        let now = start, syncer = Syncer(fetcher: FakeFetcher.sample())
        var library = Library(blygs: [try .sample()])
        let store = try settled(library)
        let whole = try Data(contentsOf: store.fileURL)

        library.blygs[0] = try await syncer.refresh(library.blygs[0], now: now)
        try store.save(library)
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(relaunched(store).load() == (library, .loaded))

        // One that found nothing new adds next to nothing: no post is written again.
        let length = try Data(contentsOf: store.journalURL).count
        library.blygs[0] = try await syncer.refresh(library.blygs[0], now: now.addingTimeInterval(60))
        try store.save(library)
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(try Data(contentsOf: store.journalURL).count - length < 200)
        #expect(relaunched(store).load() == (library, .loaded))

        // And a save of what's already there writes nothing.
        let journal = try Data(contentsOf: store.journalURL)
        try store.save(library)
        #expect(try Data(contentsOf: store.journalURL) == journal)
    }

    @Test func theNextLaunchGoesOnWithTheSameJournal() throws {
        var (store, states, _, _) = try sixSaves()
        let whole = try Data(contentsOf: store.fileURL)
        for n in 7...9 {
            store = relaunched(store)
            var library = store.load().0
            #expect(library == states.last)
            refresh(&library, n)
            try store.save(library)
            states.append(library)
        }
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(relaunched(store).load() == (states[9], .loaded))
    }

    @Test func aStoreThatHasReadNothingWritesEverything() throws {
        let (store, states, _, _) = try sixSaves()
        try relaunched(store).save(states[2])
        #expect(relaunched(store).load() == (states[2], .loaded))
    }

    @Test func theJournalStaysWithinItsLimit() throws {
        var library = library()
        let limit = 4_000, store = try settled(library, journalLimit: limit)
        var whole = try Data(contentsOf: store.fileURL), rewrites = 0
        for n in 1...40 {
            refresh(&library, n)
            try store.save(library)
            let now = try Data(contentsOf: store.fileURL)
            if now != whole { rewrites += 1; whole = now }
            if exists(store.journalURL) { #expect(try Data(contentsOf: store.journalURL).count <= limit) }
            #expect(relaunched(store).load() == (library, .loaded))
        }
        #expect((2...20).contains(rewrites))
        // Making room takes nothing from the backup: the library before it, with that one's own changes.
        try Data("{".utf8).write(to: store.fileURL)
        let (backup, outcome) = relaunched(store).load()
        #expect(outcome == .recoveredFromBackup)
        #expect(backup.blygs[0].items.count > library.blygs[0].items.count - 20)
    }

    @Test func aDayOldFileIsWrittenWhole() throws {
        let (store, states, _, _) = try sixSaves()
        var library = states[6]
        for (age, isWhole) in [(23.0, false), (25, true)] {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age * 3600)],
                                                  ofItemAtPath: store.fileURL.path(percentEncoded: false))
            let whole = try Data(contentsOf: store.fileURL), store = relaunched(store)
            #expect(store.load().0 == library)
            refresh(&library, Int(age))
            try store.save(library)
            #expect((try Data(contentsOf: store.fileURL) != whole) == isWhole)
            #expect(relaunched(store).load() == (library, .loaded))
        }
        #expect(try asAnOlderBuildReads(store.fileURL) == library)
    }

    @Test func theJournalIsProtectedAsTheLibraryIs() throws {
        let (store, _, _, _) = try sixSaves()
        func attributes(_ url: URL) throws -> [String] {
            let all = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
            let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            return ["\(String(describing: all[.protectionKey]))", "\(String(describing: all[.posixPermissions]))", "\(String(describing: excluded))"]
        }
        #expect(try attributes(store.journalURL) == attributes(store.fileURL))
    }

    // MARK: What isn't a refresh

    /// Older builds read only library.json, and the backup has to have it by the save after, as it always did.
    @Test(arguments: ["follow", "unfollow", "connect", "disconnect", "offer", "reading from", "feed", "order"])
    func aChangeToWhatsFollowedOrConnectedIsWrittenWhole(_ change: String) throws {
        var library = library()
        library.blygs[1].postingAPI = URL(string: "https://b1.example/api")
        let store = try settled(library)
        refresh(&library, 1)
        try store.save(library)
        switch change {
        case "follow": library.blygs.append(try .sample())
        case "unfollow": library.blygs.remove(at: 1)
        case "connect": library.blygs[0].postingAPI = URL(string: "https://b0.example/api")
        case "disconnect": library.blygs[1].postingAPI = nil
        case "offer": library.blygs[1].followsOffered = true
        case "reading from": library.readingFrom = library.blygs[1].origin
        case "feed": library.blygs[2].feed = FeedSource()
        default: library.blygs.swapAt(0, 1)
        }
        try store.save(library)
        #expect(try asAnOlderBuildReads(store.fileURL) == library)
        #expect(relaunched(store).load() == (library, .loaded))

        let changed = library
        refresh(&library, 2)
        try store.save(library)
        #expect(try asAnOlderBuildReads(store.backupURL) == changed)
        // From there on, only what refreshes bring.
        let whole = try Data(contentsOf: store.fileURL)
        refresh(&library, 3)
        try store.save(library)
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(relaunched(store).load() == (library, .loaded))
    }

    // MARK: What's taken away

    /// By the save after the one that takes it away, as before the journal: then it's in no file, the backup's included.
    @Test(arguments: ["withdrawn", "unfollowed", "dropped", "edited", "corrected"], [false, true])
    func whatsTakenAwayLeavesTheDisk(_ how: String, relaunching: Bool) throws {
        var library = library()
        var store = try settled(library, journalLimit: 3_000)
        // The text is everywhere it can be: library.json, the backup, and the journal of each.
        library.blygs[1].items["secret"] = item("secret", "SECRET one")
        for n in 1...30 {
            refresh(&library, n)
            library.blygs[1].items["secret"]?.versionSeenAt = start.addingTimeInterval(Double(n)) // so it's written again
            try store.save(library)
            if try files(store, with: "SECRET").count == 4 { break }
        }
        #expect(try files(store, with: "SECRET") == ["library.backup.changes", "library.backup.json", "library.changes", "library.json"])

        if relaunching { store = relaunched(store); library = store.load().0 }
        switch how {
        case "withdrawn":
            let gone = ItemDocument(id: "secret", kind: "withdrawn", version: 99, created: "", updated: "", contentHTML: "", media: [], changelog: [])
            Syncer(fetcher: FakeFetcher()).apply(gone, entry: .init(id: "secret", kind: "withdrawn", updated: "", version: 99), to: &library.blygs[1], now: start)
            #expect(library.blygs[1].items["secret"]?.document == nil)
        case "unfollowed": library.blygs.remove(at: 1)
        case "edited": library.blygs[1].items["secret"] = item("secret", "Something else", version: 2)
        case "corrected": library.blygs[1].items["secret"]?.document?.contentHTML = "Something else" // the version didn't move
        default: library.blygs[1].items["secret"] = nil
        }
        try store.save(library)
        #expect(try files(store, with: "SECRET").allSatisfy { $0.hasPrefix("library.backup") })
        #expect(relaunched(store).load() == (library, .loaded))

        if relaunching { store = relaunched(store); library = store.load().0 } // closed before the next save: still to do
        library.blygs[0].lastRefresh = start.addingTimeInterval(1_000)
        try store.save(library)
        #expect(try files(store, with: "SECRET") == [])
        #expect(relaunched(store).load() == (library, .loaded))
    }

    /// A damaged journal is kept, but not past the next thing that's taken away, which it may hold.
    @Test(arguments: [false, true])
    func whatsTakenAwayLeavesAJournalSetAsideToo(_ savedBetween: Bool) throws {
        var library = library()
        var store = try settled(library)
        library.blygs[1].items["secret"] = item("secret", "SECRET")
        try store.save(library)
        refresh(&library, 1)
        try store.save(library)
        var journal = try Data(contentsOf: store.journalURL)
        journal[journal.count - 30] ^= 1
        try journal.write(to: store.journalURL)

        store = relaunched(store)
        library = store.load().0
        #expect(library.blygs[1].items["secret"] != nil)
        if savedBetween {
            refresh(&library, 2)
            try store.save(library)
            #expect(try files(store, with: "SECRET").contains { $0.hasPrefix("library.unreadable-") })
            store = relaunched(store)
            library = store.load().0
        }
        library.blygs[1].items["secret"]?.document = nil
        try store.save(library)
        refresh(&library, 3)
        try store.save(library)
        #expect(try files(store, with: "SECRET") == [])
        #expect(relaunched(store).load() == (library, .loaded))
    }

    // MARK: Two stores

    /// The app has one, but nothing says so here. Both write everything at once; if one took the other's file for its own,
    /// what it adds to the journal next is lost. That's a matter of microseconds, so there are many tries.
    @Test func twoStoresOnOneFolderLoseNoSaveThatReturned() throws {
        for round in 0..<400 {
            let start = library(), old = try settled(start)
            defer { try? FileManager.default.removeItem(at: old.directory) }
            // A day old, so the next save is whole and the one after isn't.
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-25 * 3600)],
                                                  ofItemAtPath: old.fileURL.path(percentEncoded: false))
            let stores = [relaunched(old), relaunched(old)]
            for store in stores { #expect(store.load() == (start, .loaded)) }
            DispatchQueue.concurrentPerform(iterations: 2) { place in
                var library = start
                refresh(&library, place)
                try? stores[place].save(library)
            }
            var library = start
            refresh(&library, round % 2)
            refresh(&library, 50)
            try stores[round % 2].save(library)
            guard relaunched(old).load() == (library, .loaded) else {
                Issue.record("round \(round): a save that returned isn't there")
                return
            }
        }
    }

    // MARK: Damage

    @Test func aJournalCutAnywhereLoadsTheLastWholeSave() throws {
        let (store, states, ends, journal) = try sixSaves()
        for length in 0...journal.count {
            try journal.prefix(length).write(to: store.journalURL)
            let (library, outcome) = relaunched(store).load()
            let last = try #require(ends.lastIndex { $0 <= length })
            guard outcome == .loaded, library == states[last] else {
                Issue.record("cut to \(length) of \(journal.count): \(outcome), not the library after save \(last)")
                return
            }
        }
        // The next save goes on from there, wherever the cut was: also in the journal's first line, and at a save's end.
        for length in [0, 1, 70, ends[1] - 1, ends[1], ends[3] + 1, ends[4] + 300, journal.count - 1] {
            try journal.prefix(length).write(to: store.journalURL)
            let store = relaunched(store)
            var library = store.load().0
            refresh(&library, 50)
            let whole = try Data(contentsOf: store.fileURL)
            try store.save(library)
            #expect(try Data(contentsOf: store.fileURL) == whole)
            #expect(relaunched(store).load() == (library, .loaded))
        }
    }

    @Test func aFlippedBitAnywhereLoadsTheLastSaveBeforeIt() throws {
        let (store, states, ends, journal) = try sixSaves()
        for place in journal.indices {
            var damaged = journal
            damaged[place] ^= 1 << (place % 8)
            try damaged.write(to: store.journalURL)
            let (library, outcome) = relaunched(store).load()
            let last = try #require(ends.lastIndex { $0 <= place })
            guard outcome == .loaded, library == states[last] else {
                Issue.record("bit flipped at \(place) of \(journal.count): \(outcome), not the library after save \(last)")
                return
            }
        }
    }

    /// The saves after the damage may still be readable by someone: they're set aside, as an unreadable library.json is.
    @Test func aDamagedJournalIsSetAsideNotOverwritten() throws {
        let (store, states, ends, journal) = try sixSaves()
        var damaged = journal
        damaged[ends[2] + 100] ^= 1
        try damaged.write(to: store.journalURL)
        let next = relaunched(store)
        var library = next.load().0
        #expect(library == states[2])
        refresh(&library, 50)
        try next.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
        #expect(try asAnOlderBuildReads(store.fileURL) == library)
        let aside = try #require(try files(store).first { $0.hasPrefix("library.unreadable-") && $0.hasSuffix(".changes") })
        #expect(try Data(contentsOf: store.directory.appending(path: aside)) == damaged)
    }

    /// Closed after library.json was replaced and before its old journal went.
    @Test func aJournalIsNeverReadWithAnotherLibraryFile() throws {
        let (store, states, _, journal) = try sixSaves()
        var library = states[6]
        library.blygs.remove(at: 0)
        try store.save(library)
        try journal.write(to: store.journalURL)
        // The next save is whole (a blyg was unfollowed), and the one after goes in the journal, over the old one.
        for (n, isWhole) in [(50, true), (51, false)] {
            let next = relaunched(store), whole = try Data(contentsOf: store.fileURL)
            #expect(next.load() == (library, .loaded))
            refresh(&library, n)
            try next.save(library)
            #expect((try Data(contentsOf: store.fileURL) != whole) == isWhole)
            #expect(relaunched(store).load() == (library, .loaded))
            #expect(try !files(store, with: "post 1 of 0").contains("library.changes"))
            if isWhole { try journal.write(to: store.journalURL) }
        }
    }

    @Test func aDamagedLibraryLoadsTheBackupWithItsOwnChanges() throws {
        let (store, states, _, _) = try sixSaves()
        var library = states[6]
        library.blygs[0].followsOffered = true
        try store.save(library) // the backup is now the library.json before, and its six saves
        let damaged = try Data(contentsOf: store.fileURL).dropLast(40)
        try damaged.write(to: store.fileURL)
        let next = relaunched(store)
        #expect(next.load() == (states[6], .recoveredFromBackup))
        let aside = try #require(try files(store).first { $0.hasPrefix("library.unreadable-") })
        #expect(try Data(contentsOf: store.directory.appending(path: aside)) == damaged)
        // Closed before anything was saved, it's still there to load. Then a save, and the backup is left as it was.
        #expect(relaunched(store).load() == (states[6], .recoveredFromBackup))
        library = states[6]
        refresh(&library, 7)
        try next.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
        try Data().write(to: store.fileURL)
        #expect(relaunched(store).load() == (states[6], .recoveredFromBackup))
    }

    @Test func bothFilesDamagedStartsEmptyAndKeepsThem() throws {
        let (store, _, _, _) = try sixSaves()
        try Data("{ not json".utf8).write(to: store.fileURL)
        try Data("{ nor this".utf8).write(to: store.backupURL)
        let next = relaunched(store)
        #expect(next.load() == (Library(), .unreadable))
        #expect(try files(store).count { $0.hasPrefix("library.unreadable-") } == 2) // library.json and its journal
        #expect(try Data(contentsOf: store.backupURL) == Data("{ nor this".utf8))
        let library = library()
        try next.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
    }

    /// While the app runs: what's there is no longer what was written, so nothing is added to it, and it isn't kept as the backup.
    @Test func filesDamagedWhileRunningAreWrittenAgain() throws {
        let (store, states, _, journal) = try sixSaves()
        let backup = try Data(contentsOf: store.backupURL)
        var library = states[6]
        try Data("{ not json".utf8).write(to: store.fileURL)
        refresh(&library, 7)
        try store.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
        #expect(try Data(contentsOf: store.backupURL) == backup)

        refresh(&library, 8)
        try store.save(library)
        refresh(&library, 9)
        try store.save(library)
        try journal.write(to: store.journalURL) // not the one it left there
        refresh(&library, 10)
        try store.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
    }

    /// A write that stops part-way, as on a full disk, leaves the last save and the saves after it unharmed.
    @Test func aWriteThatFailsLosesNothing() throws {
        let fm = FileManager.default
        let (store, states, _, _) = try sixSaves()
        var library = states[6]
        let path = store.journalURL.path(percentEncoded: false)
        try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: path)
        // The folder too, so writing everything fails as well.
        let folder = store.directory.path(percentEncoded: false)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        refresh(&library, 7)
        #expect(throws: (any Error).self) { try store.save(library) }
        library.blygs[0].followsOffered = true
        #expect(throws: (any Error).self) { try store.save(library) }
        #expect(relaunched(store).load() == (states[6], .loaded))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)

        // Half a save got there, and couldn't be taken out again.
        let half = try Data(contentsOf: store.journalURL) + Data("0123 half a save".utf8)
        try half.write(to: store.journalURL)
        #expect(relaunched(store).load() == (states[6], .loaded))
        try store.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
    }

    /// Closed with the backup taken away and not yet put back, while everything was being written.
    @Test func aMissingBackupIsMadeAtTheNextSave() throws {
        let (store, states, _, _) = try sixSaves()
        try FileManager.default.removeItem(at: store.backupURL)
        let next = relaunched(store)
        var library = next.load().0
        #expect(library == states[6])
        refresh(&library, 7)
        try next.save(library)
        try Data().write(to: store.fileURL)
        #expect(relaunched(store).load() == (states[6], .recoveredFromBackup))
    }

    // MARK: Other builds

    @Test func aLibraryFromBeforeTheJournalLoadsAndIsKept() throws {
        let store = store()
        var library = library()
        try saveAsAnOlderBuild(library, to: store)
        #expect(store.load() == (library, .loaded))
        let before = library
        refresh(&library, 1)
        try store.save(library)
        #expect(relaunched(store).load() == (library, .loaded))
        #expect(try asAnOlderBuildReads(store.backupURL) == before)
        for n in 2...4 {
            refresh(&library, n)
            try store.save(library)
            #expect(relaunched(store).load() == (library, .loaded))
        }
        #expect(exists(store.journalURL))
    }

    @Test func anOlderBuildReadsTheLibraryAndItsSavesWin() throws {
        let (store, states, _, _) = try sixSaves()
        // It misses only what refreshes brought since library.json was last whole.
        var older = try asAnOlderBuildReads(store.fileURL)
        #expect(older == states[0])
        // It read that and saved nothing: the changes still count.
        #expect(relaunched(store).load() == (states[6], .loaded))
        // It saved: they don't.
        older.blygs.remove(at: 1)
        try saveAsAnOlderBuild(older, to: store)
        let next = relaunched(store)
        #expect(next.load() == (older, .loaded))
        refresh(&older, 60)
        try next.save(older)
        #expect(relaunched(store).load() == (older, .loaded))
    }

    @Test func aLibraryFromANewerBuildIsSetAsideWithItsChanges() throws {
        let (store, _, _, _) = try sixSaves()
        var newer = library()
        newer.version = 99
        try saveAsAnOlderBuild(newer, to: store)
        #expect(relaunched(store).load().1 == .recoveredFromBackup)
        #expect(try files(store).count { $0.hasPrefix("library.unreadable-") } == 2)
    }

    // MARK: With the model

    @MainActor @Test func unfollowingLeavesNothingOfTheBlygOnDisk() async throws {
        let store = store()
        let model = LibraryModel(store: store, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), buildTimeline: { $0.timeline(now: feedNow) })
        let origin = try await model.add("sample.example")
        await model.refreshAll()
        await model.saveFinished()
        #expect(try !files(store, with: "First post.").isEmpty)
        #expect(relaunched(store).load().0.blygs.map(\.origin) == [origin])
        model.remove(origin)
        await model.saveFinished()
        #expect(relaunched(store).load().0.blygs == [])
        model.save()
        await model.saveFinished()
        #expect(try files(store, with: "First post.") == [])
    }
}
