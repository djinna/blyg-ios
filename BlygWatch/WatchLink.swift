import Foundation
import WatchConnectivity

nonisolated enum WatchLinkError: Error {
    case unreachable
    case phone(String)
}

/// The watch half of WatchConnectivity. The watch holds no token: it asks the iPhone to post.
/// Shared by the screens and the Siri intent, which can run while no screen exists.
nonisolated final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    /// Called on the main queue when the iPhone sends a new list of blygs.
    var onBlygs: (@MainActor ([WatchBlyg]) -> Void)?
    private let activated = AsyncGate()

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated { session.activate() } else { activated.open() }
    }

    /// The last list the iPhone sent; the system keeps it, so it is here before the phone is reachable.
    func blygs() -> [WatchBlyg] {
        guard WCSession.isSupported() else { return [] }
        return WatchBlyg.read(context: WCSession.default.receivedApplicationContext)
    }

    func send(_ post: WatchPost) async throws(WatchLinkError) -> Void {
        guard WCSession.isSupported() else { throw .unreachable }
        start()
        await activated.wait()
        let session = WCSession.default
        guard session.isReachable else { throw .unreachable }
        let message = post.message
        let reply: WatchReply? = await withCheckedContinuation { continuation in
            nonisolated(unsafe) let message = message
            session.sendMessage(message, replyHandler: { answer in
                nonisolated(unsafe) let answer = answer
                continuation.resume(returning: WatchReply(message: answer))
            }, errorHandler: { _ in continuation.resume(returning: nil) })
        }
        switch reply {
        case .posted: return
        case .failed(let words): throw .phone(words)
        case nil: throw .unreachable
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { activated.open() }
        publishBlygs()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { publishBlygs() }

    private func publishBlygs() {
        let list = blygs()
        Task { @MainActor in onBlygs?(list) }
    }
}

/// Lets callers wait, without blocking a thread, until the session has activated.
nonisolated final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func open() {
        let toResume = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { waiting = [] }
            return waiting
        }
        toResume.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if isOpen { return true }
                waiting.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}
