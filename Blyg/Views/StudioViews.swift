import SwiftUI
import UniformTypeIdentifiers

/// Which of Studio's feeds the main list shows: Feed, Mentions, Saved, Background, Raw, then each of the owner's hoppers.
struct FeedPicker: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let reader = model.reader
        Menu {
            ForEach(ReadingLens.fixed, id: \.storageKey) { lens in
                Button { pick(lens) } label: { check(lens, reader.lens, lens.title ?? "") }
            }
            if !reader.hoppers.isEmpty {
                Divider()
                ForEach(reader.hoppers) { hopper in
                    Button { pick(.hopper(id: hopper.id)) } label: { check(.hopper(id: hopper.id), reader.lens, hopper.name) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol(of: reader.lens)).foregroundStyle(theme.pencil)
                Text(reader.title(of: reader.lens)).foregroundStyle(theme.ink)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(theme.pencil)
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(theme.sunk, in: .capsule)
            .contentShape(.capsule)
        }
        // A borderless control in a list's row: the row around it isn't a button.
        .buttonStyle(.borderless)
        .accessibilityIdentifier("feedPicker")
        .accessibilityLabel("Feed: \(reader.title(of: reader.lens))")
    }

    private func symbol(of lens: ReadingLens) -> String {
        switch lens {
        case .feed, .subscription: "newspaper"
        case .mentions: "at"
        case .saved: "bookmark"
        case .background: "square.stack"
        case .raw: "text.alignleft"
        case .hopper: "tray.full"
        }
    }

    private func pick(_ lens: ReadingLens) { Task { await model.reader.show(lens) } }

    @ViewBuilder private func check(_ lens: ReadingLens, _ current: ReadingLens, _ name: String) -> some View {
        if lens == current { Label(name, systemImage: "checkmark") } else { Text(name) }
    }
}

/// The end of one of Studio's feeds. Reaching it reads the next posts, until Studio has no more.
struct StudioFeedEnd: View {
    let feed: StudioFeed
    /// The feed's name, for the line it ends with.
    let name: String
    @Environment(\.theme) private var theme

    private struct Reached: Equatable { var rows: Int, loading: Bool, more: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let failure = feed.moreFailure {
                Text(failure)
                Button("Try again") { Task { await feed.loadMore() } }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("loadMoreAgain")
            } else if feed.loading || feed.hasMore {
                Text("Loading posts…")
            } else if feed.rows.isEmpty {
                // After a failure the notice at the top says why; "nothing yet" would be a guess.
                if feed.failure == nil { Text("Nothing in \(name) yet.") }
            } else {
                Text("That's everything your Studio has in \(name).")
            }
        }
        .font(theme.apparatus)
        .foregroundStyle(theme.soft)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Asked again whenever a read ends with this row still in view, as when the page it brought had nothing to show. The
        // read itself is a task of its own: scrolling this row away mustn't cancel it.
        .task(id: Reached(rows: feed.rows.count, loading: feed.loading, more: feed.hasMore)) {
            if feed.hasMore, !feed.loading, feed.moreFailure == nil { Task { await feed.loadMore() } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedEnd")
        .listRowSeparator(.hidden, edges: .bottom)
        .listRowBackground(theme.page)
        .listRowInsets(EdgeInsets(top: 18, leading: 24, bottom: 28, trailing: 16))
    }
}

/// Said where a follow or unfollow can't go through: it names the box the token lacks and opens Studio's Sources page,
/// where the person can do it themselves.
struct ManageMissing: View {
    let studio: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This token can't change what your Studio follows. It needs the box “\(StudioBoxes.manage.firstWords)”.")
            Link("Open Studio's Sources page", destination: StudioBoxes.sourcesPage(of: studio))
            Link("Make a new token", destination: StudioBoxes.accessPage(of: studio))
        }
        .font(.footnote)
        .buttonStyle(.borderless) // else a tap anywhere in the row opens both
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manageMissing")
    }
}

/// Signing in to the person's own Studio: what will happen, then the button that opens Studio's page.
struct SignInStep: View {
    @Environment(\.theme) private var theme
    let busy: Bool
    let signIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your Studio opens here. Enter its password, leave the boxes ticked, and tap “allow access”. Blyglet never sees the password.")
                .font(.callout)
            Button(action: signIn) {
                HStack(spacing: 8) {
                    if busy { ProgressView() }
                    Text("Sign in to your Studio")
                }
                .frame(maxWidth: .infinity)
                .foregroundStyle(busy ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.onPencil))
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
            .accessibilityIdentifier("signInButton")
        }
        .padding(.vertical, 4)
    }
}

/// What the token explainer says before a token is pasted: Studio's boxes in Studio's order, one line each.
struct TokenExplainer: View {
    let origin: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In your Studio: More, then Client access. Choose REST API and tick these.")
                .font(.callout)
            Link(destination: StudioBoxes.accessPage(of: origin)) {
                // Not a Label: in a list, one sets its icon in a column of its own, away from its words.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "key").accessibilityHidden(true)
                    Text("Open your Studio's access page")
                }
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("openAccessPage")
            ForEach(StudioBoxes.all) { box in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: box.everyday ? "checkmark.square.fill" : "square")
                        .foregroundStyle(box.everyday ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityLabel(box.everyday ? "Tick" : "Leave off")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(box.firstWords).font(.callout.weight(.semibold))
                        Text(box.inBlyglet).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("box-\(box.scope)")
            }
            Text("Leave the last two boxes off. Blyglet doesn't use them.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// After connecting: how long the token lasts, then what it turns on in Blyglet and what it leaves off.
struct ConnectedList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let access: StudioAccess

    private struct Part: Identifiable {
        var id: String
        var name: String
        var detail: String
        var on: Bool
        /// The boxes that turn it on.
        var boxes: [String]
    }

    private var parts: [Part] {
        [
            Part(id: "feeds", name: "Your Studio's feeds", detail: "Feed, Mentions, Saved, Background, Raw and your hoppers.", on: access.canRead, boxes: ["owner:read"]),
            Part(id: "posting", name: "Posting", detail: "Writes your posts as drafts and publishes them.", on: access.canDraft && access.canPublish, boxes: ["owner:draft", "owner:publish"]),
            Part(id: "following", name: "Follow and unfollow", detail: "Changes what your Studio follows, and asks it for new posts.", on: access.canManage, boxes: ["owner:manage"]),
        ]
    }

    private func detail(_ part: Part) -> String {
        guard !part.on else { return part.detail }
        return "\(part.detail) Its box: " + part.boxes.compactMap { StudioBoxes.box($0).map { "“\($0.firstWords)”" } }.joined(separator: " and ") + "."
    }

    private var signedIn: Bool { access.signedIn == true }

    var body: some View {
        if access.lastsWhileUsed(now: .now) {
            Text("You're signed in. It lasts as long as you use Blyglet at least every 90 days.").accessibilityIdentifier("signedInLine")
        } else if signedIn, let ends = access.tokenEnds {
            switch access.notice(now: .now) {
            case .ended: Label("Your sign-in ended \(Self.day(ends)). Sign in again to refresh.", systemImage: "key.slash").foregroundStyle(.orange)
            case .endsSoon: Label("Your sign-in lasts until \(Self.day(ends)). Sign in again before then.", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
            case .none: Text("You're signed in until \(Self.day(ends)). With Studio 0.84 or later it lasts as long as you use it.").accessibilityIdentifier("signedInLine")
            }
        } else if let ends = access.tokenEnds {
            switch access.notice(now: .now) {
            case .ended: Label("This token ended \(Self.day(ends)). Connect again to refresh.", systemImage: "key.slash").foregroundStyle(.orange)
            case .endsSoon: Label("This token works until \(Self.day(ends)). Connect again before then.", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
            case .none: Text("This token works until \(Self.day(ends)).")
            }
        }
        ForEach(parts) { part in row(part.name, detail(part), state: part.on ? "On" : "Off", on: part.on, id: part.id) }
        row("Agentic feed and private items", "This version of Blyglet doesn't show them.", state: "Off", on: false, id: "private")
        if parts.contains(where: { !$0.on }) {
            Text(signedIn ? "To turn on what's off, sign in again and leave that box ticked."
                          : "To turn on what's off, sign in instead, or make a new token in Studio with that box ticked and connect again.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func row(_ name: String, _ detail: String, state: String, on: Bool, id: String) -> some View {
        // LabeledContent would set On under a long description and Off beside a short one.
        let state = Text(state).foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            state
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connected-\(id)")
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).day()) }
}

/// The blygs and feeds a connected Studio follows, in place of the device's own list.
struct StudioFollowsView: View {
    @Environment(LibraryModel.self) private var model
    @Binding var showingAdd: Bool
    @Binding var addingMine: Bool
    @State private var unfollowing: StudioSubscription?
    @State private var failure: String?
    @State private var needsManage = false

    var body: some View {
        let reader = model.reader
        List {
            Section {
                ForEach(model.postingBlygs) { blyg in
                    NavigationLink(value: Route.blyg(blyg.origin)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(blyg.title).font(.headline)
                            Text(blyg.origin.absoluteString).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("connectedBlyg")
                }
                Button("Connect another blyg") { addingMine = true }.accessibilityIdentifier("connectAnotherButton")
            } header: {
                Text("Connected")
            }
            if needsManage, let studio = model.studio?.origin { Section { ManageMissing(studio: studio) } }
            if let failure { Section { Text(failure).font(.footnote).foregroundStyle(.red) } }
            Section {
                ForEach(reader.subscriptions.filter { $0.id != nil }, id: \.id) { sub in
                    NavigationLink(value: Route.subscription(sub.id ?? "")) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(StudioReader.name(of: sub)).font(.headline)
                                if sub.kind != "blyg" {
                                    Text("rss").font(.footnote.weight(.semibold)).foregroundStyle(.tint).accessibilityLabel("RSS feed")
                                }
                            }
                            Text(StudioReader.address(of: sub)?.absoluteString ?? "").font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("blygRow")
                    .swipeActions {
                        // Red, without the destructive role: with it iOS takes the row away at the tap, and the question with it.
                        Button("Unfollow") { unfollowing = sub }.tint(.red)
                    }
                    // On the row, not the list: iOS points the question at the view it belongs to.
                    .confirmationDialog("Unfollow \(StudioReader.name(of: sub))?", isPresented: Binding(get: { unfollowing?.id == sub.id }, set: { if !$0 { unfollowing = nil } }),
                                        titleVisibility: .visible) {
                        Button("Unfollow", role: .destructive) { unfollow(sub) }
                    } message: { Text(StudioFollowText.unfollow) }
                }
            } header: {
                Text("\(model.studio?.title ?? "Your Studio") follows")
            } footer: {
                if let read = reader.listRead, !reader.listIsCurrent {
                    Text("Your Studio's list as of \(read.formatted(date: .abbreviated, time: .shortened)).")
                } else if reader.listIsCurrent {
                    Text(reader.subscriptions.isEmpty ? "Nothing yet. What you add here, your Studio follows on all your devices."
                                                      : "Followed in your Studio, on all your devices.")
                }
            }
        }
        .navigationTitle("Your blygs")
        .toolbar {
            NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
                .accessibilityIdentifier("blygsSettingsButton")
            Button { showingAdd = true } label: { Label("Add a blyg", systemImage: "plus") }
                .accessibilityIdentifier("blygsAddButton")
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        // Its own task, as `LibraryModel.refreshAll` says: a redraw cancels the one SwiftUI runs.
        await Task {
            do { try await model.reader.readSubscriptions(); failure = nil } catch { failure = StudioReader.describe(error) }
        }.value
    }

    private func unfollow(_ sub: StudioSubscription) {
        guard let id = sub.id else { return }
        Task {
            do { try await model.studioUnfollow(id); failure = nil; needsManage = false }
            catch FollowFailure.needsManage { needsManage = true }
            catch { failure = StudioFollowText.describe(error) }
        }
    }
}

nonisolated enum StudioFollowText {
    static let unfollow = "Your Studio stops following it too, on all your devices. Studio keeps it in its trash for 30 days."

    static func describe(_ error: Error) -> String {
        switch error {
        case FollowFailure.alreadyFollowed: "Your Studio follows it already."
        case FollowFailure.unreachable: "Your Studio couldn't reach that address."
        case FollowFailure.needsManage: "This token can't change what your Studio follows."
        case FollowFailure.other(let message): message
        default: error.localizedDescription
        }
    }
}

/// One followed blyg or feed in a connected Studio: its details, then its posts.
struct StudioSubscriptionView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var feed: StudioFeed?
    @State private var failure: String?
    @State private var confirming = false
    @State private var needsManage = false
    @State private var replyingTo: ReplyTarget?

    private var subscription: StudioSubscription? { model.reader.subscriptions.first { $0.id == id } }
    /// The posts' own edges (`PostLink`), so the rows above them line up.
    private let insets = EdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 16)

    var body: some View {
        let name = subscription.map(StudioReader.name(of:)) ?? "this blyg"
        List {
            if let failure = failure ?? feed?.failure {
                Text(failure).font(.footnote).foregroundStyle(.red).listRowInsets(insets).listRowBackground(theme.page)
            }
            if needsManage, let studio = model.studio?.origin { ManageMissing(studio: studio).listRowInsets(insets).listRowBackground(theme.page) }
            if let sub = subscription {
                Section {
                    if let address = StudioReader.address(of: sub) {
                        LabeledContent(sub.kind == "blyg" ? "Address" : "Feed") { Text(address.absoluteString).textSelection(.enabled) }
                        if sub.kind == "blyg" { BlogrollRow(origin: address, owner: name) }
                    }
                    Button("Unfollow", role: .destructive) { confirming = true }.accessibilityIdentifier("unfollowButton")
                        .confirmationDialog("Unfollow \(name)?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Unfollow", role: .destructive, action: unfollow)
                        } message: { Text(StudioFollowText.unfollow) }
                }
                .listRowInsets(insets)
                .listRowBackground(theme.page)
            }
            if let feed {
                ForEach(feed.rows) { entry in PostLink(entry: entry, identifier: "blygPostRow") { replyingTo = $0 } }
                StudioFeedEnd(feed: feed, name: name)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.page)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.studioConnection) {
            guard feed?.connection != model.studioConnection else { return }
            let opened = model.reader.separateFeed(.subscription(id: id))
            feed = opened
            await Task { await opened?.open() }.value
        }
        .refreshable {
            guard let feed else { return }
            await Task { await model.reader.refresh(feed) }.value
        }
        .sheet(item: $replyingTo) { ComposerView(replyTo: $0) }
    }

    private func unfollow() {
        Task {
            do { try await model.studioUnfollow(id); dismiss() }
            catch FollowFailure.needsManage { needsManage = true }
            catch { failure = StudioFollowText.describe(error) }
        }
    }
}

/// Asked once the connected Studio is the source and this phone's own list has follows it lacks: add them to the Studio, save
/// them as a file, or leave them where they are. This phone's list stays as it is, whichever is chosen.
struct FollowsOfferView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var working: (done: Int, total: Int)?
    @State private var result: LibraryModel.BlogrollResult?
    /// As they were when this opened: the offer itself empties while the Studio takes them one by one, and once it's settled.
    @State private var offered: [SavedBlyg] = []
    @State private var exporting = false
    @State private var exportFailure: String?
    @State private var file = OPMLFile(data: Data())

    var body: some View {
        let them = offered.count == 1 ? "it" : "them"
        let canAdd = model.studio?.studioAccess?.canManage == true
        NavigationStack {
            List {
                if let result {
                    Section {
                        Text("\(result.added + result.addedFeeds) added to your Studio."
                             + (result.alreadyFollowing > 0 ? " \(result.alreadyFollowing) \(result.alreadyFollowing == 1 ? "was" : "were") there already." : ""))
                        if !result.notFollowed.isEmpty {
                            Text(AttributedString("Your Studio couldn't add: ") + FollowedLine.links(result.notFollowed) + AttributedString("."))
                                .accessibilityIdentifier("offerRefused")
                        }
                        if !result.notListed.isEmpty {
                            Text(AttributedString("Your Studio's list doesn't have ") + FollowedLine.links(result.notListed)
                                 + AttributedString(" at the address this phone follows, so \(result.notListed.count == 1 ? "it stays" : "they stay") on offer."))
                                .accessibilityIdentifier("offerNotListed")
                        }
                    } footer: { stays }
                    Section { Button("Done") { dismiss() }.accessibilityIdentifier("offerDone") }
                } else {
                    Section {
                        Text("Blyglet now shows what your Studio follows. This phone's own list also has \(FollowedLine.count(offered)) your Studio doesn't:")
                        ForEach(offered) { blyg in
                            VStack(alignment: .leading) {
                                Text(blyg.title)
                                Text(blyg.origin.absoluteString).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !canAdd, let studio = model.studio?.origin { Section { ManageMissing(studio: studio) } }
                    Section {
                        if let working {
                            ProgressView(value: Double(working.done), total: Double(max(working.total, 1))) {
                                Text("Adding \(working.done) of \(working.total)…").font(.footnote)
                            }
                        } else {
                            if canAdd { Button("Add \(them) to my Studio") { add() }.accessibilityIdentifier("offerAdd") }
                            Button("Save \(them) as a file") {
                                file = OPMLFile(data: LibraryModel.opml(of: offered))
                                exporting = true
                            }
                            .accessibilityIdentifier("offerSave")
                            Button("Leave \(them) on this phone") { model.settleOffer(); dismiss() }.accessibilityIdentifier("offerLeave")
                            Button("Not now") { model.offerPutOff = true; dismiss() }.accessibilityIdentifier("offerLater")
                        }
                        if let exportFailure { Text(exportFailure).font(.footnote).foregroundStyle(.red) }
                    } footer: { stays }
                }
            }
            .navigationTitle("Your follows")
            .navigationBarTitleDisplayMode(.inline)
            .fileExporter(isPresented: $exporting, document: file, contentType: .opml, defaultFilename: "blyglet-follows") { outcome in
                if case .failure(let error) = outcome { exportFailure = "The file wasn't saved. \(error.localizedDescription)" } else { exportFailure = nil }
            }
        }
        .onAppear { offered = model.followsToOffer }
        .interactiveDismissDisabled(working != nil)
    }

    private var stays: some View { Text("This phone keeps its own list either way, and goes back to it if you disconnect your Studio.") }

    private func add() {
        working = (0, offered.count)
        Task {
            result = await model.copyFollowsToStudio(offered) { done, total in working = (done, total) }
            working = nil
        }
    }
}

extension UTType {
    /// iOS declares no type for OPML. A type made from the extension puts it on the saved file; one named by an identifier nothing declares doesn't.
    nonisolated static var opml: UTType { UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml }
}

struct OPMLFile: FileDocument {
    nonisolated static var readableContentTypes: [UTType] { [UTType.opml] }
    var data: Data

    init(data: Data) { self.data = data }
    nonisolated init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    nonisolated func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
