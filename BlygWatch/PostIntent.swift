import AppIntents

/// "Post to Blyglet" in Siri, Shortcuts and the Action button. It asks for the words, confirms the words and the blyg,
/// then asks the iPhone to post, exactly as the New post screen does.
struct PostToBlygletIntent: AppIntent {
    static let title: LocalizedStringResource = "Post to Blyglet"
    static let description = IntentDescription("Posts a short text to your blyg.")

    @Parameter(title: "Post", requestValueDialog: "What do you want to post?")
    var text: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let blygs = WatchLink.shared.blygs()
        guard let blyg = blygs.first(where: { $0.origin == PostTarget.lastUsed }) ?? blygs.first else {
            return .result(dialog: IntentDialog(stringLiteral: WatchWire.notConnected))
        }
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: "Post \"\(text)\" to \(blyg.title)?")))
        do throws(WatchLinkError) {
            try await WatchLink.shared.send(WatchPost(id: UUID().uuidString, origin: blyg.origin, text: text))
            return .result(dialog: IntentDialog(stringLiteral: "Posted to \(blyg.title)."))
        } catch {
            switch error {
            case .unreachable: return .result(dialog: IntentDialog(stringLiteral: WatchWire.phoneUnreachable))
            case .phone(let words): return .result(dialog: IntentDialog(stringLiteral: words))
            }
        }
    }
}

struct BlygletShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PostToBlygletIntent(), phrases: ["Post to \(.applicationName)", "New \(.applicationName) post"],
                    shortTitle: "Post", systemImageName: "square.and.pencil")
    }
}
