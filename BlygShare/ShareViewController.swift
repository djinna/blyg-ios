import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Post to blyg" from any app's share sheet. It reads the shared page, text, or up to four photos and videos,
/// and the blygs this phone is connected to from the shared Keychain, then posts with the same code as the app.
/// A shared page that belongs to a blyg is also offered for following (`FollowOffer`).
final class ShareViewController: UIViewController {
    private var reading: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        reading = Task {
            await model.load()
            await model.checkFollow()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        reading?.cancel()
    }
}

@Observable
final class ShareModel {
    let connections: [Connection]
    var target: URL?
    var text = ""
    var link = ""
    /// The page as it was shared. Following asks about this one, never what has since been typed in the Link field.
    private var sharedPage: URL?
    var linkTitle = ""
    /// Photos and clips, in the order shared.
    var attachments: [Attachment] = []
    /// Which clips each blyg takes, as its Studio said. Asked only when there's a clip.
    private var clipLimits: [URL: ClipLimit] = [:]
    var step: PostStep?
    /// How far a try that failed got, so Post carries on from there.
    private let unfinished = UnfinishedPost()
    var error: String?
    var loading = true
    /// Cancel was tapped. The sheet only disappears a moment later, and no more photos are read meanwhile.
    private var closed = false
    /// What each blyg's Studio said when asked whether it bakes photo widths. Only a confirmed answer for the blyg
    /// being posted to shows the Size control or writes a width.
    var bakesWidth: [URL: Bool] = [:]
    var canSizePhotos: Bool { target.flatMap { bakesWidth[$0] } ?? false }
    /// Whether each blyg's token can post, as its Studio said. Only a confirmed no shows the warning.
    var access: [URL: PostingAccess] = [:]

    private let context: NSExtensionContext?
    private let tokens = KeychainTokenStore()
    private let follows = KeychainFollowStore()
    /// What to say about the shared page's blyg; nil while looking, and for a page that isn't one.
    var follow: FollowOffer?
    var followFailed = false

    init(context: NSExtensionContext?) {
        self.context = context
        connections = tokens.connections()
        target = PostTarget.choose(replyingTo: nil, connected: connections.map(\.origin), lastUsed: PostTarget.lastUsed)
    }

    var linkURL: URL? { Self.webURL(link) }

    private static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    var draft: PostDraft {
        PostDraft(text: text, link: linkURL, linkTitle: linkTitle, photos: attachments.compactMap(\.upload)).sizing(canSizePhotos)
    }

    /// Reads what was shared: a page (URL plus title), text, or photos and videos.
    func load() async {
        defer { loading = false }
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        for item in items {
            let title = (item.attributedTitle ?? item.attributedContentText)?.string
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            for provider in item.attachments ?? [] {
                guard !closed, !Task.isCancelled else { return }
                if link.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                    link = url.absoluteString
                    sharedPage = Self.webURL(link)
                    if !title.isEmpty, title != url.absoluteString { linkTitle = title }
                } else if text.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let string = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    if let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true, link.isEmpty {
                        link = url.absoluteString
                        sharedPage = Self.webURL(link)
                    } else {
                        text = string
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if hasRoom { await loadImage(provider) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    if hasRoom { attachments.append(.clip(Self.clip(provider))) }
                }
            }
        }
    }

    /// Says so when there's none left.
    private var hasRoom: Bool {
        if attachments.count < PostLimits.maxPhotos { return true }
        error = "A post takes up to \(PostLimits.maxPhotos) photos and videos. The rest weren't added."
        return false
    }

    private static func clip(_ provider: NSItemProvider) -> PickedClip {
        PickedClip(load: { started in
            try await withCheckedThrowingContinuation { waiting in
                started(provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { lent, error in
                    // The file is only there until this returns.
                    waiting.resume(with: Result {
                        guard let lent else { throw error ?? ClipPrep.Failure.unreadable }
                        return try TemporaryFile(copying: lent)
                    })
                })
            }
        }, stamp: .remembered)
    }

    /// Asks the shared page's own site whether it's a blyg. Posting doesn't wait for the answer.
    func checkFollow() async {
        guard let page = sharedPage else { return }
        follow = await FollowOffer.check(page, fetcher: URLSessionFetcher(confinedTo: page), store: follows)
    }

    func askToFollow() {
        guard case .offer(let address, let title) = follow else { return }
        do {
            try follows.save(FollowRequest(address: address, title: title, asked: .now))
            follow = .requested(title: title)
            followFailed = false
        } catch {
            followFailed = true
        }
    }

    private func loadImage(_ provider: NSItemProvider) async {
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) else {
            error = "Couldn't read that photo."
            return
        }
        var data: Data?
        if let url = item as? URL { data = try? Data(contentsOf: url) }
        else if let image = item as? UIImage { data = image.jpegData(compressionQuality: 0.9) }
        else if let raw = item as? Data { data = raw }
        guard let data, let photo = try? await PickedPhoto.made(from: data, stamp: .remembered) else {
            error = "Couldn't read that photo."
            return
        }
        attachments.append(.photo(photo))
    }

    var stampEditor: StampEditor {
        StampEditor { id, change in
            guard let index = self.attachments.firstIndex(where: { $0.id == id }) else { return }
            self.attachments[index].restamp(change)
        }
    }

    /// Reads and writes the photo by its id, never its place in a list that may have changed.
    func binding(_ photo: PickedPhoto) -> Binding<PickedPhoto> {
        Binding(get: { self.attachments.photos.first { $0.id == photo.id } ?? photo }, set: { new in
            guard let index = self.attachments.firstIndex(where: { $0.id == photo.id }) else { return }
            self.attachments[index] = .photo(new)
        })
    }

    func remove(_ id: UUID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].cancel()
        attachments.remove(at: index)
    }

    func fitClips() async {
        guard let target, let title = connections.first(where: { $0.origin == target })?.title, !attachments.clips.isEmpty else { return }
        if clipLimits[target] == nil {
            // A clip made for the last blyg's limit mustn't go to this one meanwhile.
            for clip in attachments.clips { clip.fit(nil, blygTitle: title) }
            let answer = await client(for: target)?.clipLimit() ?? .assumed
            guard !Task.isCancelled else { return }
            clipLimits[target] = answer
        }
        for clip in attachments.clips { clip.fit(clipLimits[target], blygTitle: title) }
    }

    func checkPhotoSizing() async {
        guard let target, !attachments.photos.isEmpty, bakesWidth[target] == nil, let client = client(for: target) else { return }
        let answer = await client.bakesPhotoWidth()
        guard !Task.isCancelled else { return }
        bakesWidth[target] = answer
    }

    func checkAccess() async {
        guard let target, access[target] == nil, let client = client(for: target) else { return }
        let answer = await client.postingAccess()
        guard !Task.isCancelled else { return }
        access[target] = answer
    }

    /// Said under Post to when the chosen blyg's token can't post.
    var accessWarning: String? {
        guard let target, let connection = connections.first(where: { $0.origin == target }) else { return nil }
        return access[target]?.warning(blygTitle: connection.title, fix: "To fix it, open it in Blyglet's Your blygs and tap ⓘ.")
    }

    private func client(for origin: URL) -> StudioClient? {
        guard let connection = connections.first(where: { $0.origin == origin }), let token = tokens.token(for: origin) else { return nil }
        return StudioClient(api: connection.api, token: token, transport: URLSessionTransport())
    }

    func post() {
        // A tap already queued can arrive after the button was disabled.
        guard !loading, !attachments.contains(where: \.blocksPosting) else { return }
        guard let target, let connection = connections.first(where: { $0.origin == target }),
              let token = tokens.token(for: target) else {
            error = "This phone isn't connected to that blyg any more. Open Blyglet and connect it again."
            return
        }
        let poster = Poster(client: StudioClient(api: connection.api, token: token, transport: URLSessionTransport()), origin: target)
        let draft = draft
        guard step == nil else { return } // one of those taps, with the first still sending
        error = nil
        step = .creating
        Task {
            do throws(PostFailure) {
                _ = try await poster.post(draft, unfinished: unfinished) { newStep in
                    await MainActor.run { self.step = newStep }
                }
                PostTarget.lastUsed = target
                context?.completeRequest(returningItems: [], completionHandler: nil)
            } catch {
                step = nil
                self.error = Poster.describe(error, blygTitle: connection.title)
            }
        }
    }

    func stopLookups() {
        for index in attachments.indices { attachments[index].cancel() }
    }

    func cancel() {
        closed = true
        stopLookups()
        context?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}

struct ShareView: View {
    @Bindable var model: ShareModel

    var body: some View {
        NavigationStack {
            Group {
                if model.connections.isEmpty && model.follow == nil {
                    ContentUnavailableView {
                        Label("No blyg connected", systemImage: "square.and.pencil")
                    } description: {
                        Text(Self.connectHint)
                    }
                } else if model.connections.isEmpty {
                    Form {
                        followSection
                        Section("No blyg connected") { Text(Self.connectHint) }
                    }
                } else {
                    form
                }
            }
            .onDisappear { model.stopLookups() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: SizeProbe(target: model.target, hasPhotos: !model.attachments.photos.isEmpty)) { await model.checkPhotoSizing() }
            .task(id: ClipProbe(target: model.target, clips: model.attachments.clips.map(\.id))) { await model.fitClips() }
            .task(id: model.target) { await model.checkAccess() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // With nothing to post, leaving after Follow isn't giving anything up.
                    Button(model.connections.isEmpty && model.follow?.isSettled == true ? "Done" : "Cancel") { model.cancel() }
                        .disabled(model.step != nil)
                }
                if !model.connections.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        if let step = model.step {
                            HStack(spacing: 6) {
                                ProgressView()
                                Text(step.label).font(.footnote)
                            }
                        } else {
                            Button("Post") { model.post() }
                                .disabled(model.loading || model.attachments.contains(where: \.blocksPosting) || model.draft.isEmpty || model.target == nil
                                          || (!model.link.isEmpty && model.linkURL == nil))
                        }
                    }
                }
            }
        }
    }

    private var title: String { "Post to blyg" }

    private static let connectHint = "Open Blyglet, go to Your blygs, open your blyg, tap ⓘ and connect it with a token. Then share again."

    @ViewBuilder private var followSection: some View {
        switch model.follow {
        case .offer(_, let title):
            Section {
                Text("\(title) is a blyg").font(.headline)
                Button("Follow in Blyglet") { model.askToFollow() }
            } footer: {
                if model.followFailed {
                    Text("Couldn't save that. In Blyglet, use Add a blyg.").foregroundStyle(.red)
                }
            }
        case .requested(let title):
            Section {
                Text("\(title) is a blyg").font(.headline)
                Label("Blyglet will follow it when you next open the app", systemImage: "checkmark")
            }
        case .followed(let title):
            Section {
                Label("You follow \(title)", systemImage: "checkmark")
            }
        case nil:
            EmptyView()
        }
    }

    private var form: some View {
        Form {
            followSection
            Section {
                if model.connections.count > 1 {
                    Picker("Post to", selection: $model.target) {
                        ForEach(model.connections) { Text($0.title).tag(Optional($0.origin)) }
                    }
                } else if let only = model.connections.first {
                    LabeledContent("Post to", value: only.title)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let target = model.target { Text(target.absoluteString) }
                    if let warning = model.accessWarning {
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
            }
            Section {
                TextEditor(text: $model.text)
                    .frame(minHeight: 110)
                    .accessibilityLabel("Your note")
            } footer: {
                Text("Your note, in markdown. The link goes below it.")
            }
            Section("Link") {
                TextField("https://…", text: $model.link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !model.link.isEmpty {
                    TextField("Link text (optional)", text: $model.linkTitle)
                }
                if LinkCheck.fragmentLooksSecret(model.linkURL) {
                    Label(LinkCheck.secretWarning, systemImage: "key")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            ForEach(model.attachments) { attachment in
                Section(heading(attachment)) {
                    switch attachment {
                    case .photo(let photo): photoRows(model.binding(photo))
                    case .clip(let clip): clipRows(clip)
                    }
                    let id = attachment.id
                    Button(attachment.clip == nil ? "Remove photo" : "Remove video", role: .destructive) { model.remove(id) }
                }
            }
            if let error = model.error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .disabled(model.step != nil)
    }

    /// "Photo" or "Video", with its place in the post when there are several.
    private func heading(_ attachment: Attachment) -> String {
        let word = attachment.clip == nil ? "Photo" : "Video"
        guard model.attachments.count > 1 else { return word }
        return "\(word) \((model.attachments.firstIndex { $0.id == attachment.id } ?? 0) + 1)"
    }

    @ViewBuilder private func photoRows(_ photo: Binding<PickedPhoto>) -> some View {
        photo.wrappedValue.preview.resizable().scaledToFit()
            .photoPreviewSize(model.canSizePhotos ? photo.wrappedValue.size : .full, maxHeight: 200)
            .accessibilityHidden(true)
        DescriptionField(subject: "photo", text: photo.alt)
        stampSentence(photo.wrappedValue.stamp)
        if model.canSizePhotos { PhotoSizePicker(size: photo.size) }
        StampControls(attachment: .photo(photo.wrappedValue), editor: model.stampEditor)
    }

    @ViewBuilder private func stampSentence(_ stamp: DateStamp) -> some View {
        if let sentence = stamp.sentence {
            Text("The description ends: \(sentence)").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func clipRows(_ clip: PickedClip) -> some View {
        @Bindable var clip = clip
        ClipPicture(clip: clip, maxHeight: 200)
        ClipStatus(clip: clip)
        DescriptionField(subject: "video", text: $clip.alt)
        stampSentence(clip.stamp)
        RemoveSoundToggle(clip: clip)
        StampControls(attachment: .clip(clip), editor: model.stampEditor)
    }
}
