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

    var isOK: Bool { (200..<300).contains(status) }
}

nonisolated protocol Fetching: Sendable {
    func get(_ url: URL) async throws -> FetchResult
    /// A GET with request headers: a feed's conditional request (If-None-Match, If-Modified-Since).
    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult
}

nonisolated extension Fetching {
    /// A fetcher that can't send headers just makes the plain request; the answer is then never a 304.
    func get(_ url: URL, headers: [String: String]) async throws -> FetchResult { try await get(url) }
}

nonisolated enum FetchError: Error, Equatable {
    case tooLarge
    case notHTTP
}

/// Plain GETs of public blyg files. No cookies, no credentials: reading needs none.
nonisolated struct URLSessionFetcher: Fetching {
    static let maxBytes = 8 * 1024 * 1024
    let session: URLSession

    init(configuration: URLSessionConfiguration = Self.defaultConfiguration()) {
        session = URLSession(configuration: configuration)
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
        var request = URLRequest(url: url)
        // A conditional request is answered by the server, not by the session's own cache, so a 304 arrives as one.
        if !headers.isEmpty { request.cachePolicy = .reloadIgnoringLocalCacheData }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await CappedDownload(limit: Self.maxBytes).run(session.dataTask(with: request))
        guard let http = response as? HTTPURLResponse else { throw FetchError.notHTTP }
        return FetchResult(data: data, finalURL: http.url ?? url, status: http.statusCode,
                           contentType: http.value(forHTTPHeaderField: "Content-Type"),
                           etag: http.value(forHTTPHeaderField: "ETag"),
                           lastModified: http.value(forHTTPHeaderField: "Last-Modified"))
    }
}

/// One response's body, given up as soon as it passes `limit` rather than after it has all arrived: the Share
/// extension may resolve any page shared to it, and iOS ends an extension that holds too much.
private nonisolated final class CappedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    // The session calls its delegate one message at a time, and the continuation is set before the task starts.
    private var body = Data()
    private var tooLarge = false
    private var done: CheckedContinuation<(Data, URLResponse?), Error>?

    init(limit: Int) { self.limit = limit }

    func run(_ task: URLSessionDataTask) async throws -> (Data, URLResponse?) {
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                done = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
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
        if tooLarge {
            done?.resume(throwing: FetchError.tooLarge)
        } else if let error {
            done?.resume(throwing: error)
        } else {
            done?.resume(returning: (body, task.response))
        }
        done = nil
    }
}

nonisolated enum Log {
    static let network = Logger(subsystem: "net.jdbb.blyg", category: "network")
    static let store = Logger(subsystem: "net.jdbb.blyg", category: "store")
}
