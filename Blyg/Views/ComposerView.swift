import PhotosUI
import SwiftUI

/// Write a fragment and publish it to one of your connected blygs.
struct ComposerView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var target: URL?
    @State private var text: String
    @State private var link: String
    @State private var linkTitle: String
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: MediaUpload?
    @State private var photoPreview: Image?
    @State private var alt = ""
    @State private var step: PostStep?
    @State private var error: String?
    @FocusState private var textFocused: Bool
    /// The words quoted from the post being answered, if any.
    @State private var passage: String?
    @State private var choosingPassage = false
    /// Whether the replying blyg's Studio can quote this post: nil while it's being asked.
    @State private var quoting: LibraryModel.QuoteAvailability?
    /// Your words above the quote (the default) or below it. Remembered for the next quoting reply.
    @AppStorage("quoteWordsAbove") private var wordsAbove = true

    /// Set when replying: the post this answers.
    let replyTo: ReplyTarget?
    /// The post's text, to choose a passage from (spec §2's text content). Empty when quoting isn't offered.
    let passageText: String

    init(text: String = "", link: String = "", linkTitle: String = "", replyTo: ReplyTarget? = nil,
         passageText: String = "", passage: String? = nil) {
        self.replyTo = replyTo
        self.passageText = passageText
        _passage = State(initialValue: passage)
        _text = State(initialValue: text)
        _link = State(initialValue: link)
        _linkTitle = State(initialValue: linkTitle)
    }

    private var blygs: [SavedBlyg] { model.postingBlygs }
    private var linkURL: URL? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host() != nil else { return nil }
        return url
    }
    private var draft: PostDraft {
        var draft = PostDraft(text: text, link: linkURL, linkTitle: linkTitle, photo: photo)
        draft.photo?.alt = alt
        return draft
    }
    private var linkIsInvalid: Bool { !link.trimmingCharacters(in: .whitespaces).isEmpty && linkURL == nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let replyTo { replyHeader(replyTo) }
                    targetRow
                    if let replyTo, !passageText.isEmpty { quoteControls(replyTo) }
                    if let replyTo, let passage, !wordsAbove { quoteCard(passage, from: replyTo) }
                    TextEditor(text: $text)
                        .font(theme.prose(.title3))
                        .lineSpacing(theme.proseLineSpacing)
                        .foregroundStyle(theme.ink)
                        .scrollContentBackground(.hidden)
                        // Shorter above a quote, so the quote and its buttons stay clear of the keyboard.
                        .frame(minHeight: passage != nil && wordsAbove ? 96 : 160)
                        .padding(.horizontal, -5) // TextEditor's own inset; align its text with the labels
                        .focused($textFocused)
                        .accessibilityLabel("Post text")
                        .accessibilityIdentifier("composerText")
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(replyTo == nil ? "Write a fragment" : passage == nil ? "Write your reply" : wordsAbove ? "Your words, above the quote" : "Your words, below the quote")
                                    .font(theme.prose(.title3))
                                    .foregroundStyle(theme.soft)
                                    .padding(.top, 8)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                    if let replyTo, let passage, wordsAbove { quoteCard(passage, from: replyTo) }
                    section("Link") {
                        TextField("https://…", text: $link)
                            .font(theme.apparatus)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(minHeight: 44)
                        if !link.isEmpty {
                            TextField("Link text (optional)", text: $linkTitle)
                                .font(theme.prose())
                                .frame(minHeight: 44)
                        }
                        if linkIsInvalid {
                            Text("That isn't a web address.").font(theme.apparatus).foregroundStyle(.red)
                        }
                        if LinkCheck.fragmentLooksSecret(linkURL) {
                            Label(LinkCheck.secretWarning, systemImage: "key")
                                .font(theme.apparatus).foregroundStyle(.orange)
                        }
                    }
                    section("Photo") {
                        if let photoPreview {
                            photoPreview.resizable().scaledToFit().frame(maxHeight: 220)
                                .clipShape(.rect(cornerRadius: 2))
                                .accessibilityHidden(true)
                            TextField("Describe the photo for people who can't see it", text: $alt, axis: .vertical)
                                .font(theme.prose().italic())
                                .frame(minHeight: 44)
                            Button("Remove photo", role: .destructive) { clearPhoto() }
                                .font(theme.apparatus)
                                .frame(minHeight: 44)
                        }
                        let pickLabel = photo == nil ? "Add a photo" : "Choose a different photo"
                        let pickFont = theme.apparatus
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label(pickLabel, systemImage: "photo")
                                .font(pickFont)
                                .frame(minHeight: 44)
                        }
                    }
                    Text("Markdown · line breaks are kept · a blank line starts a paragraph · \(text.unicodeScalars.count) characters")
                        .font(theme.apparatus)
                        .foregroundStyle(theme.soft)
                        .padding(.top, 14)
                    if let error {
                        Text(error)
                            .font(theme.apparatus)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                            .padding(.top, 14)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.page)
            .navigationTitle(replyTo == nil ? "New fragment" : "Reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(step != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let step {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text(label(for: step)).font(.footnote)
                        }
                    } else {
                        let canPost = !(draft.isEmpty || linkIsInvalid || target == nil || (passage != nil && quoteSubscription == nil))
                        // Text on blue only when enabled; disabled, the system's own gray reads properly.
                        Button(action: post) { Text("Post").foregroundStyle(canPost ? AnyShapeStyle(theme.onPencil) : AnyShapeStyle(.secondary)) }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .disabled(!canPost)
                            .accessibilityIdentifier("postButton")
                    }
                }
            }
            .interactiveDismissDisabled(step != nil || !draft.isEmpty || passage != nil)
            .onAppear {
                if target == nil {
                    target = PostTarget.choose(replyingTo: replyTo?.origin, connected: blygs.map(\.origin),
                                               lastUsed: PostTarget.lastUsed)
                }
                textFocused = true
            }
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .task(id: target) {
                guard let replyTo, let target, !passageText.isEmpty else { return }
                quoting = nil
                quoting = await model.quoteAvailability(postingFrom: target, replyingTo: replyTo.origin)
            }
            .sheet(isPresented: $choosingPassage) {
                if let replyTo {
                    PassagePickerView(text: passageText, blygTitle: replyTo.blygTitle) { chosen in passage = chosen }
                }
            }
        }
    }

    /// The Studio's name for the replied-to blyg, when it can quote from it.
    private var quoteSubscription: String? {
        if case .available(let id) = quoting { return id }
        return nil
    }

    /// Quote a passage, or why it can't be quoted from here; with a passage, where your words go.
    @ViewBuilder private func quoteControls(_ replyTo: ReplyTarget) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if passage != nil {
                Text("Your words").font(theme.apparatus).foregroundStyle(theme.soft)
                Picker("Your words", selection: $wordsAbove) {
                    Text("Above the quote").tag(true)
                    Text("Below the quote").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("wordsPositionPicker")
            }
            switch quoting {
            case nil:
                HStack(spacing: 6) {
                    ProgressView()
                    Text("Asking your Studio whether it can quote this post…").font(theme.apparatus).foregroundStyle(theme.soft)
                }
                .frame(minHeight: 44)
            case .available:
                if passage == nil {
                    Button { choosingPassage = true } label: {
                        Label("Quote a passage", systemImage: "text.quote").font(theme.apparatus)
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("quotePassageButton")
                }
            case .notFollowed:
                VStack(alignment: .leading, spacing: 2) {
                    Text("To quote from \(replyTo.blygTitle), follow it in \(targetTitle ?? "your blyg")'s Studio first. Following it in Blyglet doesn't reach your Studio.")
                        .font(theme.apparatus).foregroundStyle(theme.soft)
                    if let target {
                        Button("Open Studio") { openURL(target.appending(path: "studio")) }
                            .font(theme.apparatus)
                            .frame(minHeight: 44)
                    }
                }
                .accessibilityIdentifier("quoteNotFollowed")
            case .unknown(let reason):
                Text("Couldn't ask your Studio whether it can quote this post: \(reason)")
                    .font(theme.apparatus).foregroundStyle(theme.soft)
            }
        }
        .padding(.bottom, 8)
    }

    /// The quoted words as they'll read: Studio's partial-quote look, the blue rule and the source under it.
    private func quoteCard(_ passage: String, from replyTo: ReplyTarget) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(passage)
                .font(theme.prose(.callout))
                .foregroundStyle(theme.ink)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { theme.pencil.frame(width: 2) }
            Text("From \(replyTo.blygTitle)").font(theme.apparatus).foregroundStyle(theme.soft)
                .padding(.leading, 12)
            HStack(spacing: 20) {
                Button("Change passage") { choosingPassage = true }
                Button("Remove quote", role: .destructive) { self.passage = nil }
            }
            .font(theme.apparatus)
            .frame(minHeight: 44)
            .padding(.leading, 12)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quoteCard")
    }

    /// What this reply answers, in the apparatus voice with the editorial blue rule.
    private func replyHeader(_ target: ReplyTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Replying to \(target.blygTitle)", systemImage: "arrowshape.turn.up.left")
                .font(theme.apparatus)
                .foregroundStyle(theme.soft)
            if !target.excerpt.isEmpty, passage == nil {
                Text(target.excerpt)
                    .font(theme.prose(.callout))
                    .foregroundStyle(theme.ink)
                    .lineLimit(3)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { theme.pencil.frame(width: 2) }
            }
        }
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }

    /// "To [blyg]": a menu when more than one blyg is connected.
    private var targetRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(replyTo == nil ? "To" : "Reply from").font(theme.apparatus).foregroundStyle(theme.soft)
            // A bordered button, not plain text: where a post goes is the one choice that's hard to undo.
            if blygs.count > 1 {
                Menu {
                    Picker("Post to", selection: $target) {
                        ForEach(blygs) { blyg in Text(blyg.title).tag(Optional(blyg.origin)) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(targetTitle ?? "Choose a blyg").font(.headline)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                    }
                    .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(.vertical, 6)
                .accessibilityLabel(replyTo == nil ? "Post to \(targetTitle ?? "")" : "Reply from \(targetTitle ?? "")")
                .accessibilityIdentifier("postToPicker")
            } else {
                Text(targetTitle ?? "")
                    .font(.headline)
                    .foregroundStyle(theme.pencil)
                    .frame(minHeight: 44)
            }
            if let target {
                Text("Publishes on \(target.host() ?? target.absoluteString), publicly.")
                    .font(theme.apparatus).foregroundStyle(theme.soft)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// A Studio-style section: a hairline, a small label in the editorial blue, then the fields.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(theme.label)
                .tracking(0.6)
                .foregroundStyle(theme.pencil)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { theme.rule.frame(height: 1) }
    }

    private var targetTitle: String? {
        target.flatMap { model.blyg($0)?.title }
    }

    private func label(for step: PostStep) -> String {
        switch step {
        case .creating: "Sending…"
        case .uploadingPhoto: "Uploading photo…"
        case .publishing: "Publishing…"
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        error = nil
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw PhotoPrep.Failure.unreadable }
                let upload = try PhotoPrep.upload(from: data, alt: alt)
                photo = upload
                photoPreview = UIImage(data: upload.data).map(Image.init(uiImage:))
            } catch {
                clearPhoto()
                self.error = "Couldn't use that photo."
            }
        }
    }

    /// Why a quoting reply wasn't made, when it's the quote: nothing was posted either way.
    nonisolated static func describeQuoting(_ failure: PostFailure) -> String? {
        guard case .notPosted(let error) = failure else { return nil }
        switch error.status {
        case 400: return "Your Studio couldn't find those words in its copy of the post. It may not have the newest version yet. Try a shorter passage, or remove the quote. Nothing was posted."
        case 404: return "Your Studio hasn't fetched this post yet. Try again later, or remove the quote to reply without it. Nothing was posted."
        default: return nil
        }
    }

    private func clearPhoto() {
        photo = nil
        photoPreview = nil
        photoItem = nil
    }

    private func post() {
        guard let target, let poster = model.poster(for: target) else {
            error = "This phone isn't connected to that blyg any more. Connect it again in Your blygs."
            return
        }
        let title = model.blyg(target)?.title ?? "the blyg"
        let draft = draft
        let quote = passage.flatMap { words in quoteSubscription.map { ReplyQuote(subscriptionId: $0, passage: words, wordsAbove: wordsAbove) } }
        error = nil
        step = .creating
        Task {
            do throws(PostFailure) {
                _ = try await poster.post(draft, replyTo: replyTo, quote: quote) { newStep in
                    await MainActor.run { step = newStep }
                }
                step = nil
                PostTarget.lastUsed = target
                dismiss()
                await model.refresh(target)
            } catch {
                step = nil
                self.error = quote != nil ? Self.describeQuoting(error) ?? Poster.describe(error, blygTitle: title)
                                          : Poster.describe(error, blygTitle: title)
            }
        }
    }
}
