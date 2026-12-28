import Foundation

/// Brings one saved blyg up to date from its archive index (§6.2, §13.2).
/// The index is lossless, so diffing it against what's saved is complete recovery;
/// only items whose version changed are fetched. A blyg that hasn't changed costs its manifest and a bodyless answer
/// for the index (§12.3).
nonisolated struct Syncer: Sendable {
    let fetcher: any Fetching
    /// Item documents fetched per refresh, newest first; the rest follow on later refreshes.
    var maxDocumentsPerRefresh = 50
    var concurrency = 6

    enum Failure: Error, Equatable {
        case manifest(status: Int?)
        case index(status: Int?)
        case rateLimited
    }

    /// Returns the updated blyg. Throws, leaving the caller's copy untouched, if the manifest or index can't be read.
    /// `arrived`, when given, is told of each post as it comes in while others are still on their way. What it's told is
    /// only a preview: the blyg returned is put together the same way without it. A refresh that throws has told nothing.
    /// `@concurrent`: the decoding, sorting and merging run off the caller's actor. Without it this would run
    /// on the main actor whenever the model calls it, since a plain async function stays on its caller's.
    @concurrent func refresh(_ blyg: SavedBlyg, now: Date = .now,
                             arrived: (@Sendable (SavedItem) async -> Void)? = nil) async throws -> SavedBlyg {
        var blyg = blyg

        let manifestResult = await ask(BlygURL.manifest(origin: blyg.origin))
        if let status = manifestResult?.status, status == 429 || status == 503 { throw Failure.rateLimited }
        guard let manifestResult, manifestResult.isOK,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestResult.data) else {
            throw Failure.manifest(status: manifestResult?.status)
        }

        guard let indexURL = BlygURL.index(origin: blyg.origin, manifest: manifest) else { throw Failure.index(status: nil) }
        let known = knownETag(of: blyg, manifest: manifest, now: now)
        let indexResult = await ask(indexURL, ifNot: known)
        if let status = indexResult?.status, status == 429 || status == 503 { throw Failure.rateLimited }
        if known == nil || indexResult?.status != 304 { // a 304: unchanged, and everything it lists is held
            guard let indexResult, indexResult.isOK,
                  let index = try? JSONDecoder().decode(ItemIndex.self, from: indexResult.data) else {
                throw Failure.index(status: indexResult?.status)
            }
            try await fetchChanges(in: index, manifest: manifest, into: &blyg, now: now, arrived: arrived)
            // Posts past this refresh's cap, and those that failed, are found by reading the index again. So it's asked
            // whether it has changed only once everything it lists is held. A kind this build doesn't know never is:
            // the build that does must find it.
            let isComplete = index.items.allSatisfy { isHeld($0, in: blyg) }
            blyg.indexValidator = isComplete ? IndexValidator(of: indexResult, held: blyg.heldMark, now: now) : nil
        }

        blyg.manifest = manifest
        blyg.lastRefresh = now
        blyg.lastError = nil
        return blyg
    }

    /// A request the server answers, never the session's own cache, which on a host that lets files be kept for a while
    /// would hide a new post for that long. With an `etag`, the file comes only if it's no longer that one; if it is, a 304.
    private func ask(_ url: URL, ifNot etag: String? = nil) async -> FetchResult? {
        try? await fetcher.get(url, headers: etag.map { ["If-None-Match": $0] } ?? ["Cache-Control": "no-cache"])
    }

    /// What to ask with whether the index has changed. Nil when it's to be read whole whatever its server would say: the
    /// manifest has changed (a new post changes it too, and it may have moved the index), the posts saved aren't those that
    /// were when the index was read, or that was days ago. So a wrong "unchanged", the server's or ours, can't last.
    private func knownETag(of blyg: SavedBlyg, manifest: Manifest, now: Date) -> String? {
        guard let known = blyg.indexValidator, manifest == blyg.manifest, known.held == blyg.heldMark else { return nil }
        // After a refresh that failed, the small question goes first: on a slow link the whole index may be why it did.
        let isDue = !(now...now.addingTimeInterval(IndexValidator.longest)).contains(known.readAgain)
        return isDue && blyg.lastError == nil ? nil : known.etag
    }

    /// Whether what's saved is what the index lists, or newer, so its document needn't be fetched.
    private func isHeld(_ entry: ItemIndex.Entry, in blyg: SavedBlyg) -> Bool {
        guard let saved = blyg.items[entry.id] else { return false }
        if entry.version < saved.version { return true } // a replay below the watermark (§13.3)
        return entry.version == saved.version && saved.isSettled
    }

    /// Fetches the documents of the items that changed, newest first, and puts them in `blyg`.
    private func fetchChanges(in index: ItemIndex, manifest: Manifest, into blyg: inout SavedBlyg, now: Date,
                              arrived: (@Sendable (SavedItem) async -> Void)?) async throws {
        var wanted = index.items.filter { entry in
            ItemKind(rawValue: entry.kind) != nil && !isHeld(entry, in: blyg) // unknown kind: ignore (§5.3)
        }
        wanted.sort { (BlygDate.parse($0.updated) ?? .distantPast) > (BlygDate.parse($1.updated) ?? .distantPast) }
        let batch = Array(wanted.prefix(maxDocumentsPerRefresh))

        var soFar = blyg
        let fetched = try await fetchDocuments(batch, origin: blyg.origin, manifest: manifest) { entry, document in
            guard let arrived else { return }
            apply(document, entry: entry, to: &soFar, now: now)
            if let item = soFar.items[entry.id] { await arrived(item) }
        }
        for (entry, document) in fetched {
            apply(document, entry: entry, to: &blyg, now: now)
        }
    }

    private func fetchDocuments(_ entries: [ItemIndex.Entry], origin: URL, manifest: Manifest,
                                early: (ItemIndex.Entry, ItemDocument) async -> Void) async throws -> [(ItemIndex.Entry, ItemDocument)] {
        var results: [(ItemIndex.Entry, ItemDocument)] = []
        var rateLimited = false
        await withTaskGroup(of: (ItemIndex.Entry, ItemDocument?, Bool).self) { group in
            var next = 0, underWay = 0
            func addNext() {
                guard next < entries.count else { return }
                let entry = entries[next]
                next += 1
                underWay += 1
                group.addTask {
                    guard let url = BlygURL.itemDocument(id: entry.id, origin: origin, manifest: manifest),
                          let result = await ask(url) else { return (entry, nil, false) }
                    if result.status == 429 || result.status == 503 { return (entry, nil, true) }
                    guard result.isOK else { return (entry, nil, false) }
                    return (entry, try? JSONDecoder().decode(ItemDocument.self, from: result.data), false)
                }
            }
            for _ in 0..<concurrency { addNext() }
            for await (entry, document, limited) in group {
                underWay -= 1
                if limited { rateLimited = true; group.cancelAll() }
                if let document, document.id == entry.id { results.append((entry, document)) }
                if !rateLimited { addNext() }
                // Not the last one: the refresh returns with it.
                if let document, document.id == entry.id, underWay > 0 { await early(entry, document) }
            }
        }
        if rateLimited && results.isEmpty { throw Failure.rateLimited }
        return results
    }

    /// Item documents are ground truth (§13.1 rule 1). Highest version wins; a lower one is a replay and is dropped.
    func apply(_ document: ItemDocument, entry: ItemIndex.Entry, to blyg: inout SavedBlyg, now: Date) {
        let saved = blyg.items[document.id]
        if let saved, document.version < saved.version { return }
        if let saved, document.version == saved.version, saved.document != nil { return }
        guard let kind = ItemKind(rawValue: document.kind) else { return }
        let seenAt = (saved?.version == document.version ? saved?.versionSeenAt : nil) ?? now
        switch kind {
        case .withdrawn:
            // Roll up to null: drop the content, keep the watermark (§13.4).
            blyg.items[document.id] = SavedItem(id: document.id, kind: kind.rawValue, version: document.version,
                                                versionSeenAt: seenAt, document: nil)
        case .fragment, .thread:
            blyg.items[document.id] = SavedItem(id: document.id, kind: kind.rawValue, version: document.version,
                                                versionSeenAt: seenAt, document: document)
        }
    }
}

private nonisolated extension SavedItem {
    /// Nothing more to fetch for this version: its document is held, or it's withdrawn and has none.
    var isSettled: Bool { document != nil || kind == ItemKind.withdrawn.rawValue }
}

nonisolated extension SavedBlyg {
    /// One number for all that `Syncer` goes by to tell which posts are held: it changes when a post is taken out, put
    /// back at another version or loses its document, whatever did it. The same at every launch, so it can be saved.
    var heldMark: UInt64 {
        items.reduce(0) { sum, item in
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a; added up, so the order doesn't count
            for byte in "\(item.key) \(item.value.version) \(item.value.isSettled)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            return sum &+ hash
        }
    }
}
