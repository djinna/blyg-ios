import AuthenticationServices
import SwiftUI

/// One blyg's details: where it lives, following its blogroll, and, if it's yours, connecting this phone so it can post.
/// Its posts are the page before this one (`BlygPostsView`). The connect steps stay folded away until asked for:
/// most blygs you follow aren't yours.
struct BlygDetailView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webSession
    let origin: URL
    /// Opened to connect the person's own blyg: the steps start unfolded.
    var startConnecting = false

    @State private var connecting = false
    @State private var token = ""
    /// The steps for a pasted token are open: signing in comes first, and most people need nothing else.
    @State private var usingToken = false
    @State private var busy = false
    @State private var error: String?
    /// The error came from signing in, not from the pasted token: each is said beside its own button.
    @State private var signInFailed = false
    @State private var confirmingUnfollow = false
    /// Making a new token while the old one is still saved (it ends soon, or has): the token form shows again.
    @State private var replacing = false
    /// Asked before disconnecting a Studio that this phone reads from.
    @State private var confirmingDisconnect = false
    /// Following the Studio's list on this phone, before the Studio is disconnected.
    @State private var keeping: (done: Int, total: Int)?
    /// What that left out, or why nothing changed.
    @State private var keptNote: AttributedString?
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
                // beside connecting your own.
                if !blyg.isFeed, blyg.manifest.blogroll != nil {
                    Section {
                        BlogrollRow(origin: origin, owner: blyg.manifest.author?.name ?? blyg.title)
                    }
                }

                // A plain feed has no Studio: nothing to connect, and nothing to post to.
                if !blyg.isFeed { Section {
                    if model.isConnected(origin) && !replacing {
                        if let warning = access?.warning(blygTitle: blyg.title,
                                                         fix: signedIn ? "Tap “Sign in again” below and leave all the boxes ticked."
                                                            : "Tap “Connect again” below to sign in, or to use another token.") {
                            Label(warning, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .accessibilityIdentifier("tokenWarning")
                        } else {
                            Label("This phone can post here.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Button(signedIn ? "Sign in again" : "Connect again") { replacing = true }
                            .accessibilityIdentifier("connectAgainButton")
                        Link("Open Studio", destination: origin.appending(path: "studio"))
                        if let keeping {
                            ProgressView(value: Double(keeping.done), total: Double(max(keeping.total, 1))) {
                                Text("Following \(keeping.done) of \(keeping.total) on this phone…").font(.footnote)
                            }
                        } else {
                            Button("Disconnect", role: .destructive) {
                                if isSource { confirmingDisconnect = true } else { model.disconnect(origin) }
                            }
                            .accessibilityIdentifier("disconnectButton")
                            .confirmationDialog("Disconnect \(blyg.title)?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                                Button("Keep following the same blygs on this phone") { disconnectKeepingFollows() }
                                    .accessibilityIdentifier("disconnectKeep")
                                Button("Disconnect and stop reading from it", role: .destructive) { model.disconnect(origin) }
                                    .accessibilityIdentifier("disconnectPlain")
                            } message: {
                                Text("This phone goes back to the list of follows it had. Keep following the same blygs to add your Studio's to it.")
                            }
                        }
                    } else if !connecting && !startConnecting && !replacing {
                        Button("Connect it to post from this phone") { connecting = true }
                            .accessibilityIdentifier("startConnectButton")
                    } else {
                        SignInStep(busy: busy, signIn: signIn)
                        if signInFailed { errorLine }
                        if !usingToken {
                            Button("Use a token instead") { usingToken = true }
                                .disabled(busy)
                                .accessibilityIdentifier("useTokenButton")
                        } else {
                            TokenExplainer(origin: origin)
                            SecureField("Paste the token", text: $token)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("tokenField")
                            #if DEBUG
                                .onAppear { if token.isEmpty { token = ProcessInfo.processInfo.environment[LaunchFlags.pastedToken] ?? "" } }
                            #endif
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
                            if !signInFailed { errorLine }
                        }
                        if replacing { Button("Cancel") { replacing = false; usingToken = false; token = ""; error = nil }.disabled(busy) }
                    }
                    if let keptNote {
                        Text(keptNote).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("keptNote")
                    }
                } header: {
                    Text("Is this your blyg?")
                } footer: {
                    if model.isConnected(origin) || connecting || startConnecting || replacing {
                        Text("\(usingToken || (model.isConnected(origin) && !signedIn && !replacing) ? "The token" : "Your sign-in") stays in this phone's Keychain. It's sent only to \(origin.host() ?? "this blyg").")
                    } else {
                        Text("Only for a blyg you own. Reading it needs nothing.")
                    }
                } }

                if let studioAccess = blyg.studioAccess, model.isConnected(origin), !replacing {
                    Section("Connected") { ConnectedList(access: studioAccess) }
                }

                // The Studio being read isn't something this phone follows: disconnecting is how to leave it.
                if !isSource {
                    Section {
                        Button("Unfollow", role: .destructive) { confirmingUnfollow = true }
                    }
                }
            }
            .navigationTitle(blyg.title)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if startConnecting && model.isConnected(origin) { replacing = true } }
            // Asked again once connected, or connected with another token: right after Connect this is the answer that token
            // was checked with.
            .task(id: Connection(isOn: model.isConnected(origin), access: blyg.studioAccess)) {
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

    private struct Connection: Equatable { var isOn: Bool, access: StudioAccess? }

    private var isSource: Bool { model.studio?.origin == origin }

    private func disconnectKeepingFollows() {
        keeping = (0, 0)
        keptNote = nil
        Task {
            do {
                let missed = try await model.disconnectKeepingFollows(origin) { done, total in keeping = (done, total) }
                if !missed.isEmpty {
                    keptNote = AttributedString("This phone couldn't follow: ") + FollowedLine.links(missed) + AttributedString(". Your Studio still does.")
                }
            } catch FollowFailure.other(let message) {
                keptNote = AttributedString(message)
            } catch {
                keptNote = AttributedString("Nothing changed: your Studio's list couldn't be read. \(StudioReader.describe(error))")
            }
            keeping = nil
        }
    }

    private var signedIn: Bool { model.blyg(origin)?.studioAccess?.signedIn == true }

    @ViewBuilder private var errorLine: some View {
        if let error {
            Text(error).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("connectError")
        }
    }

    private func signIn() {
        busy = true
        error = nil
        signInFailed = false
        Task {
            do {
                // Closing Studio's page changes nothing, and the steps stay where they were.
                if try await model.signIn(origin, openPage: { page in try await openStudio(page) }) {
                    token = ""
                    usingToken = false
                    replacing = false
                }
            } catch {
                self.error = LibraryModel.describe(error)
                signInFailed = true
            }
            busy = false
        }
    }

    /// Studio's own page in the system's sign-in sheet. Nil when the person closes it.
    private func openStudio(_ page: URL) async throws -> URL? {
        #if DEBUG
        if let answer = Fixtures.signInAnswer(to: page) { return answer }
        #endif
        do {
            return try await webSession.authenticate(using: page, callback: .customScheme(StudioSignIn.callbackScheme),
                                                     preferredBrowserSession: nil, additionalHeaderFields: [:])
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return nil
        }
    }

    private func connect() {
        busy = true
        error = nil
        signInFailed = false
        Task {
            do {
                try await model.connect(origin, token: token)
                token = ""
                usingToken = false
                replacing = false
            } catch {
                self.error = LibraryModel.describe(error)
            }
            busy = false
        }
    }
}

/// "Follow their blogroll": reads the blyg's published blogroll (§11), asks, then follows the blygs it lists.
/// No token: a blogroll is public. It's what its publisher chose to show, not everything they read.
struct BlogrollRow: View {
    @Environment(LibraryModel.self) private var model
    let origin: URL
    let owner: String

    @State private var loading = false
    @State private var plan: LibraryModel.BlogrollPlan?
    @State private var asking = false
    @State private var following: (done: Int, total: Int)?
    @State private var outcome: AttributedString?
    /// The connected Studio would do the following, and its token can't.
    @State private var needsManage = false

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
            if needsManage, let studio = model.studio?.origin {
                ManageMissing(studio: studio)
            } else if let following {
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
        needsManage = false
        Task {
            do {
                let plan = try await model.blogrollPlan(of: origin)
                if plan.toFollow.isEmpty {
                    outcome = AttributedString(plan.alreadyFollowing > 0 ? "You follow everyone on it already." : "Its blogroll is empty.")
                } else {
                    self.plan = plan
                    asking = true
                }
            } catch FollowFailure.needsManage {
                needsManage = true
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
