import Foundation

/// Brings one plain RSS or Atom feed up to date (spec §13.6): the counterpart of `Syncer` for a subscription that
/// isn't a blyg. A feed has no archive index and no versions, so it's fetched whole and merged by synthetic id.
/// It asks first whether the feed has changed, with the validators the last fetch brought, as Studio does.
nonisolated struct FeedSyncer: Sendable {
    let fetcher: any Fetching

    enum Failure: Error, Equatable {
        /// The feed didn't answer, or answered with this status.
        case feed(status: Int?)
        /// It answered, but with something that isn't RSS or Atom (or isn't well-formed).
        case notAFeed
    }

    /// Returns the updated feed. Throws, leaving the caller's copy untouched, if it can't be fetched or read.
    /// `@concurrent`, like `Syncer.refresh`: the parsing and merging run off the caller's actor.
    @concurrent func refresh(_ blyg: SavedBlyg, now: Date = .now) async throws -> SavedBlyg {
        var headers: [String: String] = [:]
        if let etag = blyg.feed?.etag { headers["If-None-Match"] = etag }
        if let lastModified = blyg.feed?.lastModified { headers["If-Modified-Since"] = lastModified }
        let result: FetchResult
        do { result = try await fetcher.get(blyg.origin, headers: headers) } catch { throw Failure.feed(status: nil) }
        if result.status == 429 || result.status == 503 { throw Syncer.Failure.rateLimited }
        var blyg = blyg
        if result.status == 304 { // unchanged since last time
            blyg.lastRefresh = now
            blyg.lastError = nil
            return blyg
        }
        guard result.isOK else { throw Failure.feed(status: result.status) }
        guard let parsed = FeedParser.parse(result.data, base: result.finalURL) else { throw Failure.notAFeed }
        FeedEntries.apply(parsed, to: &blyg, now: now)
        blyg.feed?.etag = result.etag
        blyg.feed?.lastModified = result.lastModified
        blyg.lastRefresh = now
        blyg.lastError = nil
        return blyg
    }
}
