import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Post to blyg" from any app's share sheet. It reads the shared page, text or up to four photos,
/// and the blygs this phone is connected to from the shared Keychain, then posts with the same code as the app.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@Observable
final class ShareModel {
    let connections: [Connection]
    var target: URL?
    var text = ""
    var link = ""
    var linkTitle = ""
    var photos: [PickedPhoto] = []
    var step: PostStep?
    var error: String?
    var loading = true
    /// What each blyg's Studio said when asked whether it bakes photo widths. Only a confirmed answer for the blyg
    /// being posted to shows the Size control or writes a width.
    var bakesWidth: [URL: Bool] = [:]
    var canSizePhotos: Bool { target.flatMap { bakesWidth[$0] } ?? false }

    private let context: NSExtensionContext?
    private let tokens = KeychainTokenStore()

    init(context: NSExtensionContext?) {
        self.context = context
        connections = tokens.connections()
        target = PostTarget.choose(replyingTo: nil, connected: connections.map(\.origin), lastUsed: PostTarget.lastUsed)
    }

    var linkURL: URL? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    var draft: PostDraft {
        PostDraft(text: text, link: linkURL, linkTitle: linkTitle, photos: photos.map(\.upload)).sizing(canSizePhotos)
    }

    /// Reads what was shared: a page (URL plus title), text, or photos.
    func load() async {
        defer { loading = false }
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        for item in items {
            let title = (item.attributedTitle ?? item.attributedContentText)?.string
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            for provider in item.attachments ?? [] {
                if link.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                    link = url.absoluteString
                    if !title.isEmpty, title != url.absoluteString { linkTitle = title }
                } else if text.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let string = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    if let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true, link.isEmpty {
                        link = url.absoluteString
                    } else {
                        text = string
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if photos.count < PostLimits.maxPhotos {
                        await loadImage(provider)
                    } else {
                        error = "A post takes up to \(PostLimits.maxPhotos) photos. The rest weren't added."
                    }
                }
            }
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
        guard let data, let photo = try? PickedPhoto(data: data) else {
            error = "Couldn't read that photo."
            return
        }
        photos.append(photo)
    }

    func checkPhotoSizing() async {
        guard let target, !photos.isEmpty, bakesWidth[target] == nil,
              let connection = connections.first(where: { $0.origin == target }),
              let token = tokens.token(for: target) else { return }
        let client = StudioClient(api: connection.api, token: token, transport: URLSessionTransport())
        let answer = await client.bakesPhotoWidth()
        guard !Task.isCancelled else { return }
        bakesWidth[target] = answer
    }

    func post() {
        guard let target, let connection = connections.first(where: { $0.origin == target }),
              let token = tokens.token(for: target) else {
            error = "This phone isn't connected to that blyg any more. Open Blyglet and connect it again."
            return
        }
        let poster = Poster(client: StudioClient(api: connection.api, token: token, transport: URLSessionTransport()), origin: target)
        let draft = draft
        error = nil
        step = .creating
        Task {
            do throws(PostFailure) {
                _ = try await poster.post(draft) { newStep in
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

    func cancel() {
        context?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}

struct ShareView: View {
    @Bindable var model: ShareModel

    var body: some View {
        NavigationStack {
            Group {
                if model.connections.isEmpty {
                    ContentUnavailableView {
                        Label("No blyg connected", systemImage: "square.and.pencil")
                    } description: {
                        Text("Open Blyglet, go to Your blygs, open your blyg, tap ⓘ and connect it with a token. Then share again.")
                    }
                } else {
                    form
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: SizeProbe(target: model.target, hasPhotos: !model.photos.isEmpty)) { await model.checkPhotoSizing() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancel() }.disabled(model.step != nil)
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
                                .disabled(model.loading || model.draft.isEmpty || model.target == nil
                                          || (!model.link.isEmpty && model.linkURL == nil))
                        }
                    }
                }
            }
        }
    }

    private var title: String { "Post to blyg" }

    private var form: some View {
        Form {
            Section {
                if model.connections.count > 1 {
                    Picker("Post to", selection: $model.target) {
                        ForEach(model.connections) { Text($0.title).tag(Optional($0.origin)) }
                    }
                } else if let only = model.connections.first {
                    LabeledContent("Post to", value: only.title)
                }
            } footer: {
                if let target = model.target { Text(target.absoluteString) }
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
            ForEach($model.photos) { $photo in
                Section(model.photos.count > 1 ? "Photo \((model.photos.firstIndex { $0.id == photo.id } ?? 0) + 1)" : "Photo") {
                    photo.preview.resizable().scaledToFit()
                        .photoPreviewSize(model.canSizePhotos ? photo.upload.size : .full, maxHeight: 200)
                        .accessibilityLabel("Photo preview")
                    TextField("Describe the photo for people who can't see it", text: $photo.upload.alt, axis: .vertical)
                    if model.canSizePhotos { PhotoSizePicker(size: $photo.upload.size) }
                    let id = photo.id
                    Button("Remove photo", role: .destructive) { model.photos.removeAll { $0.id == id } }
                }
            }
            if let error = model.error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .disabled(model.step != nil)
    }
}
