import Foundation

/// What the iPhone app and the Watch app say to each other over WatchConnectivity.
/// The iPhone sends the blygs it can post to (origins and titles, never tokens) as application context;
/// the watch sends one post at a time and the iPhone answers with `Reply`.
nonisolated enum WatchWire {
    static let version = 1
    static let phoneUnreachable = "Can't reach your iPhone. Bring it nearby, or open Blyglet on it, then try again."
    static let notConnected = "Connect your blyg in Blyglet on your iPhone: open your blyg, tap ⓘ and connect it."
}

nonisolated struct WatchBlyg: Sendable, Equatable, Hashable, Identifiable {
    var origin: URL
    var title: String
    var id: URL { origin }

    static func context(_ blygs: [WatchBlyg]) -> [String: Any] {
        ["version": WatchWire.version, "blygs": blygs.map { ["origin": $0.origin.absoluteString, "title": $0.title] }]
    }

    static func read(context: [String: Any]) -> [WatchBlyg] {
        guard context["version"] as? Int == WatchWire.version, let list = context["blygs"] as? [[String: String]] else { return [] }
        return list.compactMap { entry in
            guard let origin = entry["origin"].flatMap(URL.init(string:)), let title = entry["title"] else { return nil }
            return WatchBlyg(origin: origin, title: title)
        }
    }
}

nonisolated struct WatchPost: Sendable, Equatable {
    /// One per draft: a retry of the same draft never posts twice.
    var id: String
    var origin: URL
    var text: String

    var message: [String: Any] {
        ["version": WatchWire.version, "id": id, "origin": origin.absoluteString, "text": text]
    }

    init(id: String, origin: URL, text: String) { self.id = id; self.origin = origin; self.text = text }

    init?(message: [String: Any]) {
        guard message["version"] as? Int == WatchWire.version, let id = message["id"] as? String, !id.isEmpty,
              let origin = (message["origin"] as? String).flatMap(URL.init(string:)), let text = message["text"] as? String
        else { return nil }
        self.init(id: id, origin: origin, text: text)
    }
}

nonisolated enum WatchReply: Sendable, Equatable {
    case posted
    case failed(String)

    var message: [String: Any] {
        switch self {
        case .posted: return ["ok": true]
        case .failed(let words): return ["ok": false, "error": words]
        }
    }

    init(message: [String: Any]) {
        if message["ok"] as? Bool == true { self = .posted }
        else { self = .failed(message["error"] as? String ?? "Blyglet on your iPhone didn't understand that.") }
    }
}
