import Foundation
import Observation

/// What the person is doing on the watch: pick words, check them, post.
@MainActor @Observable
final class WatchModel {
    enum Stage: Equatable {
        case start
        case check
        case posting
        case posted(String)
        case failed(String)
    }

    private(set) var blygs: [WatchBlyg] = []
    var target: URL?
    var text = ""
    var stage: Stage = .start
    /// One id per draft, kept through Try again, so the iPhone never posts the same draft twice.
    private var draftId = UUID().uuidString

    init() {
        WatchLink.shared.onBlygs = { [weak self] list in self?.setBlygs(list) }
        WatchLink.shared.start()
        setBlygs(WatchLink.shared.blygs())
        #if DEBUG
        // Simulators can't tap or dictate: `-draft <words>` opens the check screen; `-autoPost` then posts it.
        let arguments = ProcessInfo.processInfo.arguments
        if let at = arguments.firstIndex(of: "-draft"), at + 1 < arguments.count {
            submit(arguments[at + 1])
            if arguments.contains("-autoPost") { Task { try? await Task.sleep(for: .seconds(4)); post() } }
        }
        #endif
    }

    var targetBlyg: WatchBlyg? { blygs.first { $0.origin == target } }

    func setBlygs(_ list: [WatchBlyg]) {
        blygs = list
        target = PostTarget.choose(replyingTo: nil, connected: list.map(\.origin), lastUsed: target ?? PostTarget.lastUsed)
    }

    func choose(_ origin: URL) {
        target = origin
        PostTarget.lastUsed = origin
    }

    func submit(_ words: String) {
        text = words
        draftId = UUID().uuidString
        stage = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .start : .check
    }

    func post() {
        guard let blyg = targetBlyg else { stage = .failed(WatchWire.notConnected); return }
        stage = .posting
        let post = WatchPost(id: draftId, origin: blyg.origin, text: text)
        Task {
            do throws(WatchLinkError) {
                try await WatchLink.shared.send(post)
                PostTarget.lastUsed = blyg.origin
                stage = .posted(blyg.title)
                text = ""
            } catch {
                switch error {
                case .unreachable: stage = .failed(WatchWire.phoneUnreachable)
                case .phone(let words): stage = .failed(words)
                }
            }
        }
    }

    func done() { stage = .start; text = "" }
    func edit() { stage = .start }
    func backToCheck() { stage = .check }
}
