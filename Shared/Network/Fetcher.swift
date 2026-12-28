import Foundation
import os

nonisolated struct FetchResult: Sendable {
    var data: Data
    /// The URL after redirects: what subscription identity is built from (§12.2).
    var finalURL: URL
    var status: Int
    var contentType: String?
    /// The validators the server sent, for asking next time whether it has changed.
    var etag: String? = nil
    var lastModified: String? = nil
    /// How long the server says its answer may be kept, for a picture kept on the phone.
    var cacheControl: String? = nil

    var isOK: Bool { (200..<300).contains(status) }
}

nonisolated protocol Fetching: Sendable {
    func get(_ url: URL) async throws -> FetchResult
    /// A GET with request headers: a feed's conditional request (If-None-Match, If-Modified-Since).
    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult
    /// The same, but the request and every redirect of it stay on `site`'s host and port, and never step down from https;
    /// a redirect elsewhere isn't followed, so its own 3xx is the answer.
    func get(_ url: URL, headers: [String: String], confinedTo site: URL) async throws -> FetchResult
}

nonisolated extension Fetching {
    /// A fetcher that can't send headers just makes the plain request; the answer is then never a 304.
    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult { try await get(url) }
    /// A fetcher with no redirect handling of its own (a stand-in) asks the plain question.
    func get(_ url: URL, headers: [String: String], confinedTo site: URL) async throws -> FetchResult {
        try await get(url, headers: headers)
    }
}

nonisolated enum FetchError: Error, Equatable {
    case tooLarge
    case notHTTP
    case offSite
}

/// Plain GETs of public blyg files. No cookies, no credentials: reading needs none.
nonisolated struct URLSessionFetcher: Fetching {
    static let maxBytes = 8 * 1024 * 1024
    let session: URLSession
    /// When set, only this page's own site is asked, redirects included: the Share extension looks before anyone
    /// has tapped anything.
    let confinedTo: URL?
    /// The most one answer may hold: a picture's limit is its own.
    let limit: Int

    init(configuration: URLSessionConfiguration = Self.defaultConfiguration(), confinedTo: URL? = nil, limit: Int = Self.maxBytes) {
        session = URLSession(configuration: configuration)
        self.confinedTo = confinedTo
        self.limit = limit
    }

    /// The same host and port, and no step down from https.
    static func isOnSite(_ url: URL, of page: URL) -> Bool {
        let scheme = url.scheme?.lowercased(), pageScheme = page.scheme?.lowercased()
        return url.host()?.lowercased() == page.host()?.lowercased() && url.port == page.port
            && (scheme == "https" || scheme == pageScheme)
    }

    static func defaultConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["Accept": "application/json, application/rss+xml, application/atom+xml, text/xml, text/html;q=0.8, */*;q=0.5"]
        return config
    }

    func get(_ url: URL) async throws -> FetchResult { try await get(url, headers: [:]) }

    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult {
        try await get(url, headers: headers, confinedTo: nil)
    }

    func get(_ url: URL, headers: [String: String], confinedTo site: URL) async throws -> FetchResult {
        try await get(url, headers: headers, confinedTo: Optional(site))
    }

    private func get(_ url: URL, headers: [String: String], confinedTo site: URL?) async throws -> FetchResult {
        var request = URLRequest(url: url)
        // A conditional request is answered by the server, not by the session's own cache, so a 304 arrives as one.
        if !headers.isEmpty { request.cachePolicy = .reloadIgnoringLocalCacheData }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let pages = [confinedTo, site].compactMap { $0 }
        let allows: @Sendable (URL) -> Bool = { url in pages.allSatisfy { Self.isOnSite(url, of: $0) } }
        guard allows(url) else { throw FetchError.offSite }
        let (data, response) = try await CappedDownload(limit: limit, allows: allows).run(session.dataTask(with: request))
        guard let http = response as? HTTPURLResponse else { throw FetchError.notHTTP }
        return FetchResult(data: data, finalURL: http.url ?? url, status: http.statusCode,
                           contentType: http.value(forHTTPHeaderField: "Content-Type"),
                           etag: http.value(forHTTPHeaderField: "ETag"),
                           lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
                           cacheControl: http.value(forHTTPHeaderField: "Cache-Control"))
    }
}

/// One response's body, given up as soon as it passes `limit` rather than after it has all arrived: the Share
/// extension may resolve any page shared to it, and iOS ends an extension that holds too much.
private nonisolated final class CappedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private typealias Answer = Result<(Data, URLResponse?), Error>
    private let limit: Int
    private let allows: @Sendable (URL) -> Bool
    // The session calls its delegate one message at a time.
    private var body = Data()
    private var tooLarge = false
    // A cancelled task may complete before anyone is waiting, so whichever comes second finishes the job.
    private let waiting = OSAllocatedUnfairLock<(continuation: CheckedContinuation<(Data, URLResponse?), Error>?, answer: Answer?)>(uncheckedState: (nil, nil))

    init(limit: Int, allows: @escaping @Sendable (URL) -> Bool) {
        self.limit = limit
        self.allows = allows
    }

    func run(_ task: URLSessionDataTask) async throws -> (Data, URLResponse?) {
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let early = waiting.withLockUnchecked { state -> Answer? in
                    if state.answer == nil { state.continuation = continuation }
                    return state.answer
                }
                if let early { continuation.resume(with: early) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// A redirect that isn't allowed is not followed: its own 3xx is then the answer.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.map(allows) == true ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !tooLarge else { return }
        if body.count + data.count > limit {
            tooLarge = true
            body = Data()
            dataTask.cancel()
        } else {
            body.append(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let answer: Answer = if tooLarge {
            .failure(FetchError.tooLarge)
        } else if let error {
            .failure(error)
        } else {
            .success((body, task.response))
        }
        let continuation = waiting.withLockUnchecked { state in
            defer { state.continuation = nil }
            if state.continuation == nil { state.answer = answer }
            return state.continuation
        }
        continuation?.resume(with: answer)
    }
}

nonisolated enum Log {
    static let network = Logger(subsystem: "net.jdbb.blyg", category: "network")
    static let store = Logger(subsystem: "net.jdbb.blyg", category: "store")
}
