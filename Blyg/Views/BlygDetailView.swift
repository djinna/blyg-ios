import SwiftUI

/// One blyg's details: where it lives, following its blogroll, and, if it's yours, connecting this phone so it can post.
/// Its posts are the page before this one (`BlygPostsView`). The connect steps stay folded away until asked for:
/// most blygs you follow aren't yours.
struct BlygDetailView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let origin: URL
    /// Opened to connect the person's own blyg: the steps start unfolded.
    var startConnecting = false

    @State private var connecting = false
    @State private var token = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmingUnfollow = false
    @State private var importing: (done: Int, total: Int)?
    @State private var importResult: AttributedString?
    /// Whether the saved token can post, as its Studio said: nil until it answers, and when it doesn't say.
    @State private var access: PostingAccess?

    var body: some View {
        if let blyg = model.blyg(origin) {
            Form {
                Section {
                    LabeledContent(blyg.isFeed ? "Feed" : "Address") {
                        Text(blyg.origin.absoluteString).textSelection(.enabled)
                    }
                    if let generator = blyg.manifest.generator {
                        LabeledContent("Published with", value: generator)
                    }
                    if let site = blyg.feed?.site {
                        Link("Open its site", destination: site)
                    }
                } footer: {
                    if blyg.isFeed {
                        Text("A plain RSS or Atom feed, not a blyg. Its posts show as summaries, and open in Safari.")
                    }
                }

                // Any blyg may list the blygs it reads (§11). Following them needs no token, so it's here for every blyg,
                // beside keeping in step with a Studio for your own.
                if !blyg.isFeed, blyg.manifest.blogroll != nil {
                    Section {
                        BlogrollRow(origin: origin, owner: blyg.manifest.author?.name ?? blyg.title)
                    }
                }

                // A plain feed has no Studio: nothing to connect, and nothing to post to.
                if !blyg.isFeed { Section {
                    if model.isConnected(origin) {
                        if let warning = access?.warning(blygTitle: blyg.title,
                                                         fix: "Make a new token in Studio → More → Client access with read, draft and publish ticked, then tap Disconnect below and connect again with it.") {
                            Label(warning, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .accessibilityIdentifier("tokenWarning")
                        } else {
                            Label("This phone can post here.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Toggle(isOn: keepInStep) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Follow what this Studio follows")
                                Text("Now, and whenever it follows a new blyg. One way only: following or unfollowing here never changes your Studio.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(importing != nil)
                        .accessibilityIdentifier("keepInStepToggle")
                        if let importing {
                            ProgressView(value: Double(importing.done), total: Double(max(importing.total, 1))) {
                                Text("Following \(importing.done) of \(importing.total)…").font(.footnote)
                            }
                        }
                        if let importResult {
                            Text(importResult).font(.footnote).foregroundStyle(.secondary)
                        }
                        Link("Open Studio", destination: origin.appending(path: "studio"))
                        Button("Disconnect", role: .destructive) { model.disconnect(origin) }
                            .accessibilityIdentifier("disconnectButton")
                    } else if !connecting && !startConnecting {
                        Button("Connect it to post from this phone") { connecting = true }
                            .accessibilityIdentifier("startConnectButton")
                    } else {
                        connectSteps
                        SecureField("Paste the token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("tokenField")
                        HStack {
                            PasteButton(payloadType: String.self) { strings in
                                token = strings.first ?? ""
                            }
                            .labelStyle(.titleAndIcon)
                            Spacer()
                            if busy {
                                ProgressView()
                            } else {
                                let canConnect = !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                Button(action: connect) {
                                    Text("Connect").foregroundStyle(canConnect ? AnyShapeStyle(theme.onPencil) : AnyShapeStyle(.secondary))
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!canConnect)
                                    .accessibilityIdentifier("connectButton")
                            }
                        }
                        if let error {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("Is this your blyg?")
                } footer: {
                    if model.isConnected(origin) || connecting || startConnecting {
                        Text("The token stays in this phone's Keychain. It's sent only to \(origin.host() ?? "this blyg").")
                    } else {
                        Text("Only for a blyg you own. Reading it needs nothing.")
                    }
                } }

                Section {
                    Button("Unfollow", role: .destructive) { confirmingUnfollow = true }
                }
            }
            .navigationTitle(blyg.title)
            .navigationBarTitleDisplayMode(.inline)
            // Asked again once connected: right after Connect this is the answer the token was checked with.
            .task(id: model.isConnected(origin)) {
                access = model.isConnected(origin) ? await model.postingAccess(postingFrom: origin) : nil
            }
            .confirmationDialog("Unfollow \(blyg.title)?", isPresented: $confirmingUnfollow, titleVisibility: .visible) {
                Button("Unfollow", role: .destructive) {
                    model.remove(origin)
                    dismiss()
                }
            } message: {
                Text(blyg.isFeed ? "Its posts are removed from this phone. Nothing changes on the feed."
                                 : "Its posts and any saved token are removed from this phone. Nothing changes on the blyg.")
            }
        } else {
            ContentUnavailableView("Not following this blyg", systemImage: "questionmark.folder")
        }
    }

    private var connectSteps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("To post from this phone, make a token in your blyg's Studio:")
            Text("1. Open \(origin.absoluteString)studio and sign in.")
            Text("2. Go to More → Client access.")
            Text("3. Choose REST API and tick read, draft and publish.")
            Text("4. Create the token, copy it, and paste it here.")
            Text("Tokens last 30 days.").foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    /// On: follow the Studio's blygs now and keep adding new ones on refresh. Off: stop adding; nothing is unfollowed.
    private var keepInStep: Binding<Bool> {
        Binding {
            model.blyg(origin)?.studioFollows != nil
        } set: { on in
            if on { importSubscriptions() } else { model.stopKeepingInStep(origin); importResult = nil }
        }
    }

    private func importSubscriptions() {
        importResult = nil
        importing = (0, 0)
        Task {
            do {
                let result = try await model.importSubscriptions(from: origin) { done, total in importing = (done, total) }
                var text = AttributedString(FollowedLine.text(blygs: result.added, feeds: result.addedFeeds))
                if result.alreadyFollowing > 0 { text += AttributedString(" \(result.alreadyFollowing) already followed.") }
                if result.skippedHoppers > 0 {
                    text += AttributedString(result.skippedHoppers == 1 ? " 1 hopper skipped." : " \(result.skippedHoppers) hoppers skipped.")
                }
                if !result.failed.isEmpty { text += AttributedString(" Couldn't add: ") + FollowedLine.links(result.failed) + AttributedString(".") }
                if result.retrying > 0 { text += AttributedString(" Blyglet will try again the next time it opens.") }
                importResult = text
            } catch {
                importResult = AttributedString((error as? StudioError).map { $0.status == 403 ? "This token can't read the Studio's subscriptions." : $0.message }
                    ?? error.localizedDescription)
            }
            importing = nil
        }
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            do {
                try await model.connect(origin, token: token)
                token = ""
            } catch {
                self.error = LibraryModel.describe(error)
            }
            busy = false
        }
    }
}

/// "Follow their blogroll": reads the blyg's published blogroll (§11), asks, then follows the blygs it lists.
/// No token: a blogroll is public. It's what its publisher chose to show, not everything they read.
private struct BlogrollRow: View {
    @Environment(LibraryModel.self) private var model
    let origin: URL
    let owner: String

    @State private var loading = false
    @State private var plan: LibraryModel.BlogrollPlan?
    @State private var asking = false
    @State private var following: (done: Int, total: Int)?
    @State private var outcome: AttributedString?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: read) {
                HStack {
                    Label("Follow their blogroll", systemImage: "person.2")
                    Spacer()
                    if loading { ProgressView() }
                }
            }
            .disabled(loading || following != nil)
            .accessibilityIdentifier("blogrollButton")
            if let following {
                ProgressView(value: Double(following.done), total: Double(max(following.total, 1))) {
                    Text("Following \(following.done) of \(following.total)…").font(.footnote)
                }
            } else {
                Text(outcome ?? AttributedString("The blygs \(owner) chose to list."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("blogrollNote")
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible, presenting: plan) { plan in
            Button(plan.toFollow.count == 1 ? "Follow it" : "Follow up to \(plan.toFollow.count)") { follow(plan) }
                .accessibilityIdentifier("confirmBlogrollButton")
        } message: { plan in
            Text(plan.alreadyFollowing > 0 ? "You follow \(plan.alreadyFollowing) others on it already. \(Self.feedsNote)" : Self.feedsNote)
        }
    }

    static let feedsNote = "Plain RSS and Atom feeds are followed too, as summaries that open in Safari."

    private var question: String {
        guard let plan else { return "" }
        return plan.toFollow.count == 1 ? "Follow the 1 new entry on \(owner)'s blogroll?"
                                        : "Follow the \(plan.toFollow.count) new entries on \(owner)'s blogroll?"
    }

    private func read() {
        loading = true
        outcome = nil
        Task {
            do {
                let plan = try await model.blogrollPlan(of: origin)
                if plan.toFollow.isEmpty {
                    outcome = AttributedString(plan.alreadyFollowing > 0 ? "You follow everyone on it already." : "Its blogroll is empty.")
                } else {
                    self.plan = plan
                    asking = true
                }
            } catch LibraryModel.BlogrollFailure.unreadable(let status) {
                outcome = AttributedString(status.map { "Its blogroll answered \($0). Try again later." } ?? "Couldn't reach its blogroll. Try again later.")
            } catch {
                outcome = AttributedString("This blyg doesn't publish a blogroll.")
            }
            loading = false
        }
    }

    private func follow(_ plan: LibraryModel.BlogrollPlan) {
        following = (0, plan.toFollow.count)
        Task {
            let result = await model.followBlogroll(plan, of: origin) { done, total in following = (done, total) }
            var text = AttributedString(FollowedLine.text(blygs: result.added, feeds: result.addedFeeds))
            if result.alreadyFollowing > 0 { text += AttributedString(" \(result.alreadyFollowing) already followed.") }
            if !result.notFollowed.isEmpty {
                text += AttributedString(" Couldn't follow: ") + FollowedLine.links(result.notFollowed) + AttributedString(".")
            }
            outcome = text
            following = nil
        }
    }
}
