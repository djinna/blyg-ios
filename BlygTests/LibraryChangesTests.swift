import Foundation
import os
import Testing
@testable import Blyg

/// `LibraryStore` saves what a refresh brought in library.changes, beside library.json. This is the only copy of what a
/// person follows, so: a save that returned is never lost, whatever happens to one of the files, and what's taken away goes.
@Suite("Saving what changed")
struct LibraryChangesTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000) // a whole second, which is what the file keeps

    private func store(changesLimit: Int = 128 * 1024) -> LibraryStore {
        LibraryStore(directory: .temporaryDirectory.appending(path: "blyg tests \(UUID().uuidString)"), changesLimit: changesLimit)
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

    /// What a refresh does: a new post on two blygs, and on all of them the times and what a feed is asked with.
    private func refresh(_ library: inout Library, _ n: Int) {
        for place in library.blygs.indices {
            library.blygs[place].lastRefresh = start.addingTimeInterval(Double(n))
            library.blygs[place].manifest.updated = "2026-12-01T00:00:\(n + 10)Z"
            library.blygs[place].feed?.etag = "\"\(n)\""
            library.blygs[place].feed?.lastModified = "\(n)"
        }
        for place in library.blygs.indices.prefix(2) { library.blygs[place].items["new\(n)"] = item("new\(n)", "post \(n) of \(place)") }
    }

    private typealias Files = [String: Data]

    private func files(_ store: LibraryStore) throws -> Files {
        let names = try FileManager.default.contentsOfDirectory(atPath: store.directory.path(percentEncoded: false))
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: store.directory.appending(path: $0))) })
    }

    /// The names of the store's files that have this text in them.
    private func files(_ store: LibraryStore, with text: String) throws -> [String] {
        try files(store).filter { $0.value.range(of: Data(text.utf8)) != nil }.keys.sorted()
    }

    /// Puts these files, and no others, where the store is, as another launch of the app would find them.
    private func put(_ files: Files, in store: LibraryStore) throws {
        try? FileManager.default.removeItem(at: store.directory)
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: store.directory.appending(path: name)) }
    }

    /// library.json as a build from before the changes file reads it, which knows nothing of the rest.
    private func asAnOlderBuildReads(_ store: LibraryStore) throws -> Library {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Library.self, from: Data(contentsOf: store.fileURL))
    }

    private func saveAsAnOlderBuild(_ library: Library, to store: LibraryStore) throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(library).write(to: store.fileURL, options: [.atomic])
    }

    /// A store with a whole library.json and three refreshes since.
    private func refreshed() throws -> (store: LibraryStore, whole: Library, now: Library) {
        let store = store(), whole = library()
        var now = whole
        try store.save(whole)
        for n in 1...3 {
            refresh(&now, n)
            try store.save(now)
        }
        #expect(try asAnOlderBuildReads(store) == whole)
        #expect(store.load() == (now, .loaded))
        return (store, whole, now)
    }

    // MARK: What's written

    @Test func aRefreshWritesOnlyWhatItBrought() async throws {
        let now = start, syncer = Syncer(fetcher: FakeFetcher.sample()), store = store()
        var library = Library(blygs: [try .sample()])
        try store.save(library)
        let whole = try Data(contentsOf: store.fileURL)

        library.blygs[0] = try await syncer.refresh(library.blygs[0], now: now)
        try store.save(library)
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(store.load() == (library, .loaded))

        // One that found nothing new writes no post again once they're in library.json.
        library.readingFrom = library.blygs[0].origin
        try store.save(library)
        library.blygs[0] = try await syncer.refresh(library.blygs[0], now: now.addingTimeInterval(60))
        try store.save(library)
        #expect(try Data(contentsOf: store.changesURL).count < 200)
        #expect(store.load() == (library, .loaded))
    }

    /// A new member that nobody thought about either has every refresh write everything again, or, in a type the changes
    /// take whole, may leave an author's old words on disk. Decide which in `LibraryChanges`, then add it here.
    @Test func everyMemberHasBeenThoughtAbout() throws {
        func members(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }
        let broughtByARefresh: Set = ["lastRefresh", "manifest", "lastError", "items", "feed", "publicTheme", "indexValidator"]
        let writtenWhole: Set = ["origin", "addedAt", "postingAPI", "studioAccess", "followsOffered"]
        #expect(members(try SavedBlyg.sample()) == broughtByARefresh.union(writtenWhole))
        // Of a post, `document` may only come, and `id` is the author's. The rest is numbers and dates.
        #expect(members(item("a", "b")) == ["kind", "version", "versionSeenAt", "id", "document"])
        // Colors, dates and tags: nothing in words.
        #expect(members(PublicTheme(checkedAt: start)) == ["pencilLight", "pencilDark", "checkedAt", "etag", "lastModified"])
    }

    @Test func everyFileHasASecondCopyProtectedTheSame() throws {
        let (store, _, _) = try refreshed()
        #expect(try Data(contentsOf: store.backupURL) == Data(contentsOf: store.fileURL))
        #expect(try Data(contentsOf: store.backupChangesURL) == Data(contentsOf: store.changesURL))
        func attributes(_ url: URL) throws -> [String] {
            let all = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
            let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            return ["\(String(describing: all[.protectionKey]))", "\(String(describing: all[.posixPermissions]))", "\(String(describing: excluded))"]
        }
        for url in [store.changesURL, store.backupChangesURL, store.backupURL] {
            #expect(try attributes(url) == attributes(store.fileURL))
        }
    }

    @Test func theChangesStayWithinTheirLimit() throws {
        let store = store(changesLimit: 4_000)
        var library = library()
        try store.save(library)
        var whole = try Data(contentsOf: store.fileURL), wholes = 0
        for n in 1...40 {
            refresh(&library, n)
            try store.save(library)
            let now = try Data(contentsOf: store.fileURL)
            if now != whole { wholes += 1; whole = now }
            if let changes = try files(store)["library.changes"] { #expect(changes.count <= 4_000) }
            if n % 2 == 0 { #expect(store.load() == (library, .loaded)) } // half of them as after a launch
        }
        #expect(store.load() == (library, .loaded))
        #expect((2...20).contains(wholes))
    }

    @Test func aDayOldFileIsWrittenWhole() throws {
        var (store, _, library) = try refreshed()
        for (age, isWhole) in [(23.0, false), (25, true)] {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age * 3600)],
                                                  ofItemAtPath: store.fileURL.path(percentEncoded: false))
            let whole = try Data(contentsOf: store.fileURL)
            #expect(store.load() == (library, .loaded))
            refresh(&library, Int(age))
            try store.save(library)
            #expect((try Data(contentsOf: store.fileURL) != whole) == isWhole)
            #expect(store.load() == (library, .loaded))
        }
        #expect(try asAnOlderBuildReads(store) == library)
    }

    /// Older builds read only library.json.
    @Test(arguments: ["follow", "unfollow", "connect", "disconnect", "offer", "reading from", "feed", "order"])
    func aChangeToWhatsFollowedOrConnectedIsWrittenWhole(_ change: String) throws {
        let store = store()
        var library = library()
        library.blygs[1].postingAPI = URL(string: "https://b1.example/api")
        try store.save(library)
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
        #expect(try asAnOlderBuildReads(store) == library)
        #expect(try files(store).keys.sorted() == ["library.backup.json", "library.json"])
        // From there on, only what refreshes bring.
        let whole = try Data(contentsOf: store.fileURL)
        refresh(&library, 2)
        try store.save(library)
        #expect(try Data(contentsOf: store.fileURL) == whole)
        #expect(store.load() == (library, .loaded))
    }

    // MARK: What's taken away

    /// From every file, by the save that takes it away: from library.json and the backup, or from the changes if it only
    /// came since.
    @Test(arguments: ["withdrawn", "unfollowed", "dropped", "edited", "corrected"], [false, true])
    func whatsTakenAwayLeavesTheDisk(_ how: String, cameSince: Bool) throws {
        let store = store()
        var library = library()
        if cameSince { try store.save(library) }
        library.blygs[1].items["secret"] = item("secret", "SECRET")
        try store.save(library)
        refresh(&library, 1)
        library.blygs[1].items["secret"]?.versionSeenAt = start.addingTimeInterval(1) // so the changes have it either way
        try store.save(library)
        #expect(try files(store, with: "SECRET") == ["library.backup.changes"] + (cameSince ? [] : ["library.backup.json"])
            + ["library.changes"] + (cameSince ? [] : ["library.json"]))

        switch how {
        case "withdrawn":
            let gone = ItemDocument(id: "secret", kind: "withdrawn", version: 9, created: "", updated: "", contentHTML: "", media: [], changelog: [])
            Syncer(fetcher: FakeFetcher()).apply(gone, entry: .init(id: "secret", kind: "withdrawn", updated: "", version: 9), to: &library.blygs[1], now: start)
            #expect(library.blygs[1].items["secret"]?.document == nil)
        case "unfollowed": library.blygs.remove(at: 1)
        case "edited": library.blygs[1].items["secret"] = item("secret", "Something else", version: 2)
        case "corrected": library.blygs[1].items["secret"]?.document?.contentHTML = "Something else" // the version didn't move
        default: library.blygs[1].items["secret"] = nil
        }
        try store.save(library)
        #expect(try files(store, with: "SECRET") == [])
        #expect(store.load() == (library, .loaded))
    }

    /// What an author says besides posts: the old words go too, by the save that has the new ones.
    @Test(arguments: ["title", "author's name", "bio", "author's link", "site", "feed's site", "post's id"])
    func whatAnAuthorChangesLeavesTheDisk(_ what: String) throws {
        let store = store()
        var library = library()
        func say(_ words: String) {
            let link = URL(string: "https://\(words).example/")!
            switch what {
            case "title": library.blygs[1].manifest.title = words
            case "author's name": library.blygs[1].manifest.author = Author(name: words)
            case "bio": library.blygs[1].manifest.author = Author(name: "Sam", bio: words)
            case "author's link": library.blygs[1].manifest.author = Author(name: "Sam", url: link.absoluteString)
            case "site": library.blygs[1].manifest.site = link.absoluteString
            case "feed's site": library.blygs[1].feed = FeedSource(site: link)
            default: library.blygs[1].items["old"]?.id = words
            }
        }
        say("SECRET")
        try store.save(library)
        refresh(&library, 1)
        try store.save(library)
        #expect(try files(store, with: "SECRET").contains("library.json"))
        say("Else")
        refresh(&library, 2)
        try store.save(library)
        #expect(try files(store, with: "SECRET") == [])
        #expect(store.load() == (library, .loaded))
    }

    // MARK: Closed or damaged at any point

    /// Every state a save cut short can leave, each with any one file missing or damaged as well: what loads is the save
    /// before or that one, whole, and the next save leaves everything right and nothing of what was taken away.
    @Test func aSaveCutShortAnywhereWithAnyOneFileDamagedLosesNothing() throws {
        let store = store(), probe = self.store()
        var library = library()
        library.blygs[2].items["secret"] = item("secret", "SECRET")
        try store.save(library)
        var states = 0
        for n in 1...8 {
            let was = library, before = try files(store)
            refresh(&library, n)
            if n == 3 { library.blygs[1].lastError = "Couldn't reach it" }
            if n == 4 { library.blygs[0].items["new2"] = nil } // came since library.json: no need to write that
            if n == 5 { library.blygs[2].items["secret"]?.document = nil }
            if n == 7 { library.blygs.remove(at: 0) }
            try store.save(library)
            let after = try files(store)

            var steps = [before]
            for name in after["library.json"] == before["library.json"] ? ["library.backup.changes", "library.changes"]
                : ["library.backup.json", "library.json", "library.changes", "library.backup.changes"] {
                steps.append(steps[steps.count - 1])
                steps[steps.count - 1][name] = after[name]
            }
            #expect(steps.last == after)
            for (step, files) in steps.enumerated() {
                for damaged in [nil] + files.keys.sorted().map(Optional.some) {
                    for damage in damaged == nil ? [0] : [0, 1, 2] {
                        var files = files
                        if let name = damaged, let data = files[name] {
                            files[name] = [nil, data.prefix(data.count / 2), Data(count: data.count)][damage]
                        }
                        states += 1
                        let what: Comment = "save \(n), \(step) steps in, \(damaged ?? "nothing") damaged (\(damage))"
                        try put(files, in: probe)
                        let (loaded, outcome) = probe.load()
                        #expect(loaded == was || loaded == library, what)
                        if step == 0 { #expect(loaded == was, what) }
                        if step == steps.count - 1 { #expect(loaded == library, what) }
                        #expect(outcome == (damaged == "library.json" ? .recoveredFromBackup : .loaded), what)
                        #expect(probe.load().0 == loaded, what) // closed again before anything was saved

                        var next = loaded
                        for place in next.blygs.indices { next.blygs[place].items["secret"]?.document = nil }
                        refresh(&next, 50)
                        try probe.save(next)
                        #expect(try Data(contentsOf: probe.backupURL) == Data(contentsOf: probe.fileURL), what)
                        #expect(probe.load() == (next, .loaded), what)
                        #expect(try self.files(probe, with: "SECRET").allSatisfy { $0.hasPrefix("library.unreadable") }, what)
                    }
                }
            }
        }
        #expect(states > 300)
    }

    @Test func aFlippedBitAnywhereInTheChangesIsNoticed() throws {
        let (store, whole, now) = try refreshed()
        let good = try Data(contentsOf: store.changesURL)
        for place in good.indices {
            var damaged = good
            damaged[place] ^= 1 << (place % 8)
            try damaged.write(to: store.changesURL)
            guard store.load() == (now, .loaded) else {
                Issue.record("bit flipped at \(place) of \(good.count)")
                return
            }
        }
        // In both copies: library.json by itself, and the next save has everything again.
        var damaged = good
        damaged[good.count / 2] ^= 1
        for url in [store.changesURL, store.backupChangesURL] { try damaged.write(to: url) }
        #expect(store.load() == (whole, .loaded))
        try store.save(now)
        #expect(store.load() == (now, .loaded))
    }

    /// Damage that changes neither its size nor its end, found before library.json is needed from it.
    @Test func aBackupDamagedInItsMiddleIsWrittenAgainAfterALaunch() throws {
        var (store, _, library) = try refreshed()
        var damaged = try Data(contentsOf: store.backupURL)
        damaged[damaged.count / 2] ^= 1
        try damaged.write(to: store.backupURL)
        #expect(store.load() == (library, .loaded))
        refresh(&library, 7)
        try store.save(library)
        #expect(try Data(contentsOf: store.backupURL) == Data(contentsOf: store.fileURL))
        try Data("{ not json".utf8).write(to: store.fileURL)
        #expect(store.load() == (library, .recoveredFromBackup))
    }

    /// Posts that went missing leave no other trace. Nothing is said when one of the two copies is good.
    @Test(arguments: [[], ["library.changes"], ["library.changes", "library.backup.changes"]])
    func changesThatCouldntBeUsedAreReported(_ damaged: [String]) throws {
        let reports = OSAllocatedUnfairLock<[String]>(initialState: [])
        var (store, _, _) = try refreshed()
        store.report = { report in reports.withLock { $0.append(report) } }
        for name in damaged { try Data("not it".utf8).write(to: store.directory.appending(path: name)) }
        _ = store.load()
        #expect(reports.withLock { $0.count { $0.hasPrefix("library.changes (6 bytes) is damaged") } } == (damaged.count == 2 ? 1 : 0))
    }

    @Test func aDamagedLibraryIsSetAsideNotOverwritten() throws {
        var (store, _, library) = try refreshed()
        let damaged = try Data(contentsOf: store.fileURL).dropLast(40)
        try damaged.write(to: store.fileURL)
        #expect(store.load() == (library, .recoveredFromBackup))
        refresh(&library, 7)
        try store.save(library)
        #expect(store.load() == (library, .loaded))
        #expect(try files(store).first { $0.key.hasPrefix("library.unreadable-") }?.value == damaged)
    }

    @Test func bothLibrariesDamagedStartsEmptyAndKeepsThem() throws {
        let (store, _, _) = try refreshed()
        try Data("{ not json".utf8).write(to: store.fileURL)
        try Data("{ nor this".utf8).write(to: store.backupURL)
        #expect(store.load() == (Library(), .unreadable))
        let left = try files(store)
        #expect(left.first { $0.key.hasPrefix("library.unreadable-") }?.value == Data("{ not json".utf8))
        #expect(left["library.backup.json"] == Data("{ nor this".utf8))
        // Opened again before anything is saved: the first file has been set aside, and it's no new phone all the same.
        #expect(store.load() == (Library(), .unreadable))
    }

    /// While the app runs: the next save writes everything again.
    @Test(arguments: ["library.json", "library.backup.json", "library.changes"], [false, true])
    func aFileDamagedOrGoneWhileRunningIsWrittenAgain(_ name: String, gone: Bool) throws {
        var (store, _, library) = try refreshed()
        let url = store.directory.appending(path: name)
        if gone { try FileManager.default.removeItem(at: url) } else { try Data("{ not json".utf8).write(to: url) }
        refresh(&library, 7)
        try store.save(library)
        #expect(try Data(contentsOf: store.backupURL) == Data(contentsOf: store.fileURL))
        #expect(store.load() == (library, .loaded))
    }

    @Test func aWriteThatFailsLosesNothing() throws {
        var (store, _, library) = try refreshed()
        let before = try files(store)
        let folder = store.directory.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        refresh(&library, 7)
        #expect(throws: (any Error).self) { try store.save(library) }
        library.blygs[0].followsOffered = true
        #expect(throws: (any Error).self) { try store.save(library) }
        #expect(try files(store) == before)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        try store.save(library)
        #expect(store.load() == (library, .loaded))
    }

    /// What this build would write but couldn't read (here, a version it refuses) replaces nothing.
    @Test func aLibraryThatCouldntBeReadBackIsntWritten() throws {
        var (store, _, library) = try refreshed()
        let before = try files(store), was = library
        library.version = 99
        #expect(throws: (any Error).self) { try store.save(library) }
        #expect(try files(store) == before)
        #expect(store.load() == (was, .loaded))
    }

    // MARK: Two stores

    /// The app has one, but nothing says so here. Neither takes the other's library.json for its own.
    @Test func twoStoresOnOneFolderLoseNoSaveThatReturned() throws {
        for round in 0..<200 {
            let start = library(), stores = [store()]
            defer { try? FileManager.default.removeItem(at: stores[0].directory) }
            let both = stores + [LibraryStore(directory: stores[0].directory)]
            try both[0].save(start)
            DispatchQueue.concurrentPerform(iterations: 2) { place in
                var library = start
                library.blygs[place].followsOffered = true
                try? both[place].save(library)
            }
            var library = start
            library.blygs[round % 2].followsOffered = true
            refresh(&library, 50)
            try both[round % 2].save(library)
            guard both[0].load() == (library, .loaded) else {
                Issue.record("round \(round): a save that returned isn't there")
                return
            }
        }
    }

    // MARK: Other builds

    @Test func aLibraryFromAnOlderBuildLoadsAndIsKept() throws {
        let store = store()
        var library = library()
        try saveAsAnOlderBuild(library, to: store)
        #expect(store.load() == (library, .loaded))
        for n in 1...3 {
            refresh(&library, n)
            try store.save(library)
            #expect(store.load() == (library, .loaded))
        }
        #expect(try files(store).count == 4)
    }

    @Test func anOlderBuildReadsTheLibraryAndItsSavesWin() throws {
        let (store, whole, now) = try refreshed()
        // It misses only what refreshes brought since library.json was last whole.
        var older = try asAnOlderBuildReads(store)
        #expect(older == whole)
        // It read that and saved nothing: the changes still count.
        #expect(store.load() == (now, .loaded))
        // It saved: they don't, and they go.
        older.blygs.remove(at: 1)
        try saveAsAnOlderBuild(older, to: store)
        #expect(store.load() == (older, .loaded))
        refresh(&older, 60)
        try store.save(older)
        #expect(store.load() == (older, .loaded))
        #expect(try files(store, with: "post 1 of 0") == [])
    }

    // MARK: With the model

    @MainActor @Test func unfollowingLeavesNothingOfTheBlygOnDisk() async throws {
        let store = store()
        let model = LibraryModel(store: store, fetcher: FakeFetcher.sample(), tokens: MemoryTokenStore(), buildTimeline: { $0.timeline(now: feedNow, reusing: $1) })
        let origin = try await model.add("sample.example")
        await model.refreshAll()
        await model.saveFinished()
        #expect(try !files(store, with: "First post.").isEmpty)
        model.remove(origin)
        await model.saveFinished()
        #expect(try files(store, with: "First post.") == [])
        #expect(store.load().0.blygs == [])
    }
}
