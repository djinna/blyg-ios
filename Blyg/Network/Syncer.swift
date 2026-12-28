import Foundation

/// Brings one saved blyg up to date from its archive index (§6.2, §13.2).
/// The index is lossless, so diffing it against what's saved is complete recovery;
/// only items whose version changed are fetched. It asks first whether the manifest and the index have changed since
/// the last refresh (§12.3): when neither has, two bodyless answers are the whole refresh.
nonisolated struct Syncer: Sendable {
    let fetcher: any Fetching
    /// Item documents fetched per refresh, newest first; the rest follow on later refreshes.
    var maxDocumentsPerRefresh = 50
    var concurrency = 6
    /// Shared by the blygs of one refresh: the whole indexes on their way at once. Nil for a blyg refreshed alone.
    var indexTurns: Turns?

    enum Failure: Error, Equatable {
        case manifest(status: Int?)
        case index(status: Int?)
        case rateLimited
    }

    /// Returns the updated blyg. Throws, leaving the caller's copy untouched, if the manifest or index can't be read.
    /// `arrived` is handed each post as it comes in, while others are still on their way: the last to come is only in the
    /// blyg returned, right after it. A refresh that throws has handed over nothing.
    /// `@concurrent`: the decoding, sorting and merging run off the caller's actor. Without it this would run
    /// on the main actor whenever the model calls it, since a plain async function stays on its caller's.
    @concurrent func refresh(_ blyg: SavedBlyg, now: Date = .now,
                             arrived: @Sendable (SavedItem) async -> Void = { _ in }) async throws -> SavedBlyg {
        var blyg = blyg
        var validators = SyncValidators()

        let manifestURL = BlygURL.manifest(origin: blyg.origin)
        let knownManifest = blyg.validators?.manifest?.asked(of: manifestURL)
        let manifestResult = await ask(manifestURL, known: knownManifest)
        if let status = manifestResult?.status, status == 429 || status == 503 { throw Failure.rateLimited }
        let manifest: Manifest
        if knownManifest != nil, manifestResult?.status == 304 { // unchanged since last time
            manifest = blyg.manifest
            validators.manifest = knownManifest
        } else {
            guard let manifestResult, manifestResult.isOK,
                  let decoded = try? JSONDecoder().decode(Manifest.self, from: manifestResult.data) else {
                throw Failure.manifest(status: manifestResult?.status)
            }
            manifest = decoded
            validators.manifest = Validator(of: manifestResult, from: manifestURL)
        }

        guard let indexURL = BlygURL.index(origin: blyg.origin, manifest: manifest) else { throw Failure.index(status: nil) }
        // Only what the index at this address said last time: a manifest that has moved it makes it a new one.
        let knownIndex = blyg.validators?.index?.asked(of: indexURL)
        // Whole indexes all at once can take so long to share a slow link that every one of them runs out of time, at
        // each refresh again. So those take turns: where nothing is known to ask with, and after a refresh that failed.
        // The others mostly answer that nothing has changed, and don't wait.
        let indexResult = if let indexTurns, knownIndex == nil || blyg.lastError != nil {
            await indexTurns.take { await ask(indexURL, known: knownIndex) }
        } else {
            await ask(indexURL, known: knownIndex)
        }
        if let status = indexResult?.status, status == 429 || status == 503 { throw Failure.rateLimited }
        if knownIndex != nil, indexResult?.status == 304 { // unchanged, and everything it lists is held
            validators.index = knownIndex
        } else {
            guard let indexResult, indexResult.isOK,
                  let index = try? JSONDecoder().decode(ItemIndex.self, from: indexResult.data) else {
                throw Failure.index(status: indexResult?.status)
            }
            try await fetchChanges(in: index, manifest: manifest, into: &blyg, now: now, arrived: arrived)
            // Posts past this refresh's cap, and those that failed, are found by reading the index again. So it's asked
            // whether it has changed only once everything it lists is held. A kind this build doesn't know never is:
            // the build that does must find it.
            if index.items.allSatisfy({ isHeld($0, in: blyg) }) {
                validators.index = Validator(of: indexResult, from: indexURL)
            }
        }

        blyg.manifest = manifest
        blyg.validators = validators
        blyg.lastRefresh = now
        blyg.lastError = nil
        return blyg
    }

    /// A request the server answers, never the session's own cache, which on a host that lets files be kept for a while
    /// would hide a new post for that long. With `known`, it asks whether the file has changed: a 304 says it hasn't.
    private func ask(_ url: URL, known: Validator? = nil) async -> FetchResult? {
        try? await fetcher.get(url, headers: known?.headers ?? ["Cache-Control": "no-cache"])
    }

    /// Whether what's saved is what the index lists, or newer, so its document needn't be fetched.
    private func isHeld(_ entry: ItemIndex.Entry, in blyg: SavedBlyg) -> Bool {
        guard let saved = blyg.items[entry.id] else { return false }
        if entry.version < saved.version { return true } // a replay below the watermark (§13.3)
        return entry.version == saved.version && (saved.document != nil || saved.kind == ItemKind.withdrawn.rawValue)
    }

    /// Fetches the documents of the items that changed, newest first, and puts each in `blyg` as it comes in.
    private func fetchChanges(in index: ItemIndex, manifest: Manifest, into blyg: inout SavedBlyg, now: Date,
                              arrived: @Sendable (SavedItem) async -> Void) async throws {
        var wanted = index.items.filter { entry in
            ItemKind(rawValue: entry.kind) != nil && !isHeld(entry, in: blyg) // unknown kind: ignore (§5.3)
        }
        wanted.sort { (BlygDate.parse($0.updated) ?? .distantPast) > (BlygDate.parse($1.updated) ?? .distantPast) }
        let entries = wanted.prefix(maxDocumentsPerRefresh)

        let origin = blyg.origin
        var rateLimited = false
        var received = 0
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
                if !rateLimited { addNext() } // first, so the next request doesn't wait for the hand-over
                guard let document, document.id == entry.id else { continue }
                received += 1
                apply(document, entry: entry, to: &blyg, now: now)
                if underWay > 0, let item = blyg.items[entry.id] { await arrived(item) }
            }
        }
        if rateLimited && received == 0 { throw Failure.rateLimited }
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

/// Lets a few callers through at a time, in the order they came. A cancelled caller keeps its place: the ones ahead of it
/// finish early too when their refresh is cancelled, and its own work then ends as soon as it starts.
actor Turns {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(atOnce: Int) { free = atOnce }

    func take<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        let result = await work()
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } // the turn goes straight to the next
        return result
    }
}
