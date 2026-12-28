import AVFoundation
import CoreLocation
import PhotosUI
import SwiftUI

/// Write a fragment and publish it to one of your connected blygs.
struct ComposerView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var target: URL?
    @State private var text: String
    @State private var link: String
    @State private var linkTitle: String
    /// What the photo picker hands back; emptied as soon as each pick is read into `attachments`.
    @State private var pickedItems: [PhotosPickerItem] = []
    /// The same for the video picker. A video has its row at once, and is read and converted there.
    @State private var pickedVideos: [PhotosPickerItem] = []
    /// True while picked photos are being read; Add and Post wait for it, so no photo is missed or reordered.
    @State private var importing = false
    /// Reading and preparing the picked photos, so closing the composer can stop it.
    @State private var importTask: Task<Void, Never>?
    /// Photos and clips, in the order added.
    @State private var attachments: [Attachment] = []
    private var photos: [PickedPhoto] { attachments.photos }
    private var room: Int { PostLimits.maxPhotos - attachments.count }
    @State private var showingCamera = false
    /// What each blyg's Studio said when asked whether it bakes photo widths, by blyg. Only a confirmed answer for the
    /// blyg being posted to shows the Size control or writes a width.
    @State private var bakesWidth: [URL: Bool] = [:]
    private var canSizePhotos: Bool { target.flatMap { bakesWidth[$0] } ?? false }
    /// Which clips each blyg takes, as its Studio said. Asked only when there's a clip.
    @State private var clipLimits: [URL: ClipLimit] = [:]
    /// Whether each blyg's token can post, as its Studio said. Only a confirmed no shows the warning.
    @State private var access: [URL: PostingAccess] = [:]
    @State private var step: PostStep?
    /// How far a try that failed got, so Post carries on from there.
    @State private var unfinished = UnfinishedPost()
    @State private var error: String?
    /// The post is out but a stamped copy isn't in Photos: said before the composer closes.
    @State private var copyNote: String?
    /// Where the cursor is in the post text, to find the `@` word being typed.
    @State private var selection: TextSelection?
    /// Each posting blyg's address book, as read since the composer opened.
    @State private var contacts: [URL: [StudioContact]] = [:]
    @FocusState private var textFocused: Bool
    /// The token warning showed at an accessibility size before onAppear's focus took effect, so that focus is undone.
    @State private var focusLandsAfterWarning = false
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
        PostDraft(text: text, link: linkURL, linkTitle: linkTitle, photos: attachments.compactMap(\.upload)).sizing(canSizePhotos)
    }
    /// The `@` word at the cursor, when someone in the posting blyg's address book matches it.
    private var mention: (query: Mentions.Query, people: [StudioContact])? {
        guard textFocused, step == nil, let target, let book = contacts[target],
              case .selection(let range) = selection?.indices, range.isEmpty,
              let query = Mentions.query(in: text, cursor: range.lowerBound) else { return nil }
        let people = Mentions.suggestions(for: query.letters, in: book)
        return people.isEmpty ? nil : (query, people)
    }
    private var linkIsInvalid: Bool { !link.trimmingCharacters(in: .whitespaces).isEmpty && linkURL == nil }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let replyTo { replyHeader(replyTo) }
                    targetRow.id("targetRow")
                    if let replyTo, !passageText.isEmpty { quoteControls(replyTo) }
                    if let replyTo, let passage, !wordsAbove { quoteCard(passage, from: replyTo) }
                    TextEditor(text: $text, selection: $selection)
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
                        .id("editor")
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
                    section(attachments.title) {
                        ForEach(attachments) { attachment in
                            switch attachment {
                            case .photo(let photo): photoRow(binding(photo))
                            case .clip(let clip): clipRow(clip)
                            }
                        }
                        if room > 0 {
                            // Side by side, or one under the other where the text is too large for that.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 20) { addButtons }
                                VStack(alignment: .leading, spacing: 0) { addButtons }
                            }
                            if importing {
                                HStack(spacing: 6) {
                                    ProgressView()
                                    Text("Reading photos…").font(theme.apparatus).foregroundStyle(theme.soft)
                                }
                            }
                        } else {
                            Text("Up to \(PostLimits.maxPhotos) photos and videos in a post.")
                                .font(theme.apparatus).foregroundStyle(theme.soft)
                        }
                    }
                    .disabled(step != nil) // what is sent was snapshotted at Post; editing now would only look effective
                    .id("photos")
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
                            .accessibilityIdentifier("composerError")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            // At the accessibility sizes the header alone fills the space above the bar, hiding the word being typed.
            .onChange(of: mention != nil) { _, shown in
                if shown, dynamicTypeSize.isAccessibilitySize { scroller.scrollTo("editor", anchor: .top) }
            }
            // There too, iOS keeps the focused editor above the keyboard, which pushes the warning's opening words off
            // the top and wins over scrolling back. So before anything is typed, the keyboard waits for a tap on the text.
            .onChange(of: tokenWarning != nil) { _, shown in
                guard shown, dynamicTypeSize.isAccessibilitySize, text.isEmpty else { return }
                focusLandsAfterWarning = !textFocused // onAppear's focus is applied later than it's asked for
                textFocused = false
                scroller.scrollTo("targetRow", anchor: .top)
            }
            .onChange(of: textFocused) { _, focused in
                guard focused, focusLandsAfterWarning else { return }
                focusLandsAfterWarning = false
                textFocused = false
                scroller.scrollTo("targetRow", anchor: .top)
            }
            #if DEBUG
            // At once, not after a wait: a later scroll can move the screen between a UI test finding a button and tapping it.
            .task(id: attachments.count + attachments.clips.count { !$0.blocksPosting }) {
                if attachments.count > 0, LaunchFlags.has(LaunchFlags.seedPhotos) || LaunchFlags.has(LaunchFlags.seedClip) { scroller.scrollTo("photos", anchor: .top) }
            }
            #endif
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let mention {
                    MentionBar(people: mention.people) { person in insert(person, at: mention.query) }
                }
            }
            .background(theme.page)
            .navigationTitle(replyTo == nil ? "New fragment" : "Reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        importTask?.cancel()
                        for index in attachments.indices { attachments[index].cancel() }
                        dismiss()
                    }
                    .disabled(step != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let step {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text(label(for: step)).font(.footnote)
                        }
                    } else {
                        let canPost = !(importing || attachments.contains(where: \.blocksPosting) || draft.isEmpty || linkIsInvalid || target == nil || (passage != nil && quoteSubscription == nil))
                        // Text on blue only when enabled; disabled, the system's own gray reads properly.
                        Button(action: post) { Text("Post").foregroundStyle(canPost ? AnyShapeStyle(theme.onPencil) : AnyShapeStyle(.secondary)) }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .disabled(!canPost)
                            .accessibilityIdentifier("postButton")
                    }
                }
            }
            .interactiveDismissDisabled(step != nil || !draft.isEmpty || !attachments.isEmpty || passage != nil)
            .alert("Posted", isPresented: Binding(get: { copyNote != nil }, set: { if !$0 { copyNote = nil } })) {
                Button("OK") { dismiss() }
            } message: {
                Text(copyNote ?? "")
            }
            .onDisappear {
                importTask?.cancel() // swiped away, too
                for attachment in attachments { updateStamp(attachment.id) { $0.withdrawLookup() } }
            }
            .onAppear {
                if target == nil {
                    target = PostTarget.choose(replyingTo: replyTo?.origin, connected: blygs.map(\.origin),
                                               lastUsed: PostTarget.lastUsed)
                }
                #if DEBUG
                textFocused = !LaunchFlags.has(LaunchFlags.seedPhotos) && !LaunchFlags.has(LaunchFlags.seedClip)
                if LaunchFlags.has(LaunchFlags.forgetStamp) { PhotoStamp.forget() }
                if attachments.isEmpty, let count = LaunchFlags.value(after: LaunchFlags.seedPhotos).flatMap(Int.init) {
                    attachments = Self.seededPhotos(count).map(Attachment.photo)
                }
                if attachments.clips.isEmpty, let seconds = LaunchFlags.value(after: LaunchFlags.seedClip).flatMap(Double.init) {
                    attachments.append(.clip(Self.seededClip(seconds)))
                }
                if attachments.isEmpty, LaunchFlags.has(LaunchFlags.seedTakenPhoto) {
                    let (image, metadata) = SeededPhoto.taken()
                    take(image, metadata: metadata)
                }
                #else
                textFocused = true
                #endif
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker(onTake: take).ignoresSafeArea()
            }
            .onChange(of: pickedItems) { _, items in loadPhotos(items) }
            .onChange(of: pickedVideos) { _, items in addVideos(items) }
            .task(id: SizeProbe(target: target, hasPhotos: !photos.isEmpty)) {
                guard let target, !photos.isEmpty, bakesWidth[target] == nil else { return }
                let answer = await model.bakesPhotoWidth(postingFrom: target)
                guard !Task.isCancelled else { return }
                bakesWidth[target] = answer
            }
            .task(id: ClipProbe(target: target, clips: attachments.clips.map(\.id))) {
                guard let target, !attachments.clips.isEmpty else { return }
                let title = targetTitle ?? "your blyg"
                if clipLimits[target] == nil {
                    // A clip made for the last blyg's limit mustn't go to this one meanwhile.
                    for clip in attachments.clips { clip.fit(nil, blygTitle: title) }
                    let answer = await model.clipLimit(postingTo: target)
                    guard !Task.isCancelled else { return }
                    clipLimits[target] = answer
                }
                for clip in attachments.clips { clip.fit(clipLimits[target], blygTitle: title) }
            }
            .task(id: target) {
                guard let target, access[target] == nil else { return }
                let answer = await model.postingAccess(postingFrom: target)
                guard !Task.isCancelled else { return }
                access[target] = answer
            }
            .task(id: target) {
                guard let target else { return }
                let book = await model.contacts(postingFrom: target)
                guard !Task.isCancelled else { return }
                contacts[target] = book
            }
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

    /// The system's pickers for photos and for videos, and the camera where there is one. Videos have a picker of their own
    /// because they're asked for as filmed, and photos as the system sees fit.
    @ViewBuilder private var addButtons: some View {
        let pickLabel = photos.isEmpty ? "Add photos" : "Add more photos"
        let pickFont = theme.apparatus
        PhotosPicker(selection: $pickedItems, maxSelectionCount: room,
                     selectionBehavior: .ordered, matching: .images) {
            Label(pickLabel, systemImage: "photo")
                .font(pickFont)
                .frame(minHeight: 44)
        }
        .disabled(importing)
        .accessibilityIdentifier("addPhotos")
        PhotosPicker(selection: $pickedVideos, maxSelectionCount: room, selectionBehavior: .ordered, matching: .videos,
                     preferredItemEncoding: .current) {
            Label("Add video", systemImage: "video")
                .font(pickFont)
                .frame(minHeight: 44)
        }
        .disabled(importing)
        .accessibilityIdentifier("addVideo")
        if hasCamera {
            Button(action: openCamera) {
                Label("Take photo", systemImage: "camera")
                    .font(theme.apparatus)
                    .frame(minHeight: 44)
            }
            .disabled(importing)
            .accessibilityIdentifier("takePhoto")
        }
    }

    private var hasCamera: Bool {
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.stubCamera) { return true }
        if LaunchFlags.has(LaunchFlags.noCamera) { return false }
        #endif
        return UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    private func openCamera() {
        textFocused = false
        error = nil
        #if DEBUG
        if LaunchFlags.has(LaunchFlags.stubCamera) {
            let shot = Self.stubShot()
            take(shot.image, metadata: shot.metadata)
            return
        }
        #endif
        // Refused, the camera opens black and says nothing, so ask before opening it and say so here instead.
        // This is the system's own question, asked once; afterwards it answers at once.
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) {
                showingCamera = true
            } else {
                error = "Blyglet can't use the camera. You can allow it in Settings."
            }
        }
    }

    /// A taken photo joins the picked ones, and its file goes to Photos as taken straight away, posted or not,
    /// so cancelling the post doesn't lose it. A stamped copy follows at Post.
    private func take(_ image: UIImage, metadata: [String: Any]) {
        guard room > 0 else { return }
        importing = true // Add and Post wait, as for picked photos
        nonisolated(unsafe) let metadata = metadata // the camera's own values, which nothing changes once handed over
        Task {
            defer { importing = false }
            guard let file = await CameraPhoto.prepare(image, metadata: metadata),
                  let photo = try? await PickedPhoto.made(fromTakenFile: file, stamp: .remembered) else {
                error = "Couldn't use that photo."
                return
            }
            attachments.append(.photo(photo))
            Task { // apart from the import, so Post doesn't wait on the Photos permission
                let saved = await PhotoLibrary.add(file, takenAt: photo.stamp.metadata.date, location: nil)
                updatePhoto(photo.id) { $0.taken?.originalSaved = saved }
            }
        }
    }

    #if DEBUG
    /// What `-stubCamera` hands over in the camera's place: a sensor-shaped picture held upright, with a date.
    private static func stubShot() -> (image: UIImage, metadata: [String: Any]) {
        let size = CGSize(width: 4032, height: 3024)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let flat = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let image = flat.cgImage.map { UIImage(cgImage: $0, scale: 1, orientation: .right) } ?? flat
        return (image, ["{Exif}": ["DateTimeOriginal": "2026:12:01 10:30:00"]])
    }
    #endif

    private func insert(_ person: StudioContact, at query: Mentions.Query) {
        let result = Mentions.insert(person.handle, at: query, in: text)
        text = result.text
        selection = TextSelection(insertionPoint: result.cursor)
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
            if let tokenWarning {
                Label(tokenWarning, systemImage: "exclamationmark.triangle")
                    .font(theme.apparatus).foregroundStyle(.orange)
                    .padding(.top, 6)
                    .accessibilityIdentifier("tokenWarning")
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// Said under the blyg being posted to when its token can't post.
    private var tokenWarning: String? {
        guard let target, let title = targetTitle else { return nil }
        return access[target]?.warning(blygTitle: title, fix: "To fix it, open it in Your blygs and tap ⓘ.")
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
        step.label
    }

    #if DEBUG
    /// Generated pictures in distinct colors, for screenshots.
    private static func seededPhotos(_ count: Int) -> [PickedPhoto] {
        (0..<min(count, PostLimits.maxPhotos)).compactMap { index in
            let size = CGSize(width: 1200, height: 800)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor(hue: CGFloat(index) / 5 + 0.05, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            let data = LaunchFlags.has(LaunchFlags.datedPhotos) ? SeededPhoto.dated(image, index: index)
                : image.jpegData(compressionQuality: 0.8)
            return data.flatMap { try? PickedPhoto(data: $0, alt: "Sample photo \(index + 1)", stamp: .remembered) }
        }
    }
    #endif

    #if DEBUG
    /// A generated video, for the UI tests and screenshots. With `-holdClip` its conversion never ends.
    private static func seededClip(_ seconds: Double) -> PickedClip {
        let load = { (_: @escaping @Sendable (Progress) -> Void) async throws in
            try await SeededClip.make(seconds: seconds, width: 1280, height: 720, dated: !LaunchFlags.has(LaunchFlags.undatedClip))
        }
        guard LaunchFlags.has(LaunchFlags.holdClip) else { return PickedClip(load: load, stamp: .remembered) }
        return PickedClip(load: load, stamp: .remembered, convert: { _, _, _, _ in
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        })
    }
    #endif

    /// Previews are decorative (the description beside each says what the photo shows): only the fixture UI tests,
    /// which measure them, expose one to accessibility.
    private var measuresPreviews: Bool {
        #if DEBUG
        LaunchFlags.has(LaunchFlags.seedPhotos) || LaunchFlags.has(LaunchFlags.seedTakenPhoto)
        #else
        false
        #endif
    }

    /// One photo with its preview, its description and Remove.
    @ViewBuilder private func photoRow(_ photo: Binding<PickedPhoto>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            photo.wrappedValue.preview.resizable().scaledToFit()
                .photoPreviewSize(canSizePhotos ? photo.wrappedValue.size : .full, maxHeight: 220)
                .clipShape(.rect(cornerRadius: 2))
                .accessibilityHidden(!measuresPreviews)
                .accessibilityIdentifier("photoPreview")
                #if DEBUG
                // The fixture UI tests read each preview's frame, and wait for the size check's answer before asserting.
                .accessibilityValue(target.flatMap { bakesWidth[$0] } == nil ? "checking" : "checked")
                #endif
            if let note = savedNote(photo.wrappedValue) {
                Text(note.words)
                    .font(theme.apparatus).foregroundStyle(theme.soft)
                    .accessibilityIdentifier(note.id)
            }
            DescriptionField(subject: "photo", text: photo.alt)
                .font(theme.prose().italic())
                .frame(minHeight: 44)
            stampSentence(photo.wrappedValue.stamp)
            if canSizePhotos { PhotoSizePicker(size: photo.size).frame(minHeight: 44) }
            StampControls(attachment: .photo(photo.wrappedValue), editor: stampEditor, soft: theme.soft)
            let id = photo.wrappedValue.id // read before the list changes, not from the row's binding while it does
            Button("Remove photo", role: .destructive) {
                remove(id)
            }
                .font(theme.apparatus)
                .frame(minHeight: 44)
        }
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    /// What the stamp adds to the description, under it.
    @ViewBuilder private func stampSentence(_ stamp: DateStamp) -> some View {
        if let sentence = stamp.sentence {
            Text("The description ends: \(sentence)")
                .font(theme.apparatus).foregroundStyle(theme.soft)
                .accessibilityIdentifier("stampSentence")
        }
    }

    /// One clip with its frame, how its conversion is going, its description, "Remove sound", its stamp and Remove.
    private func clipRow(_ clip: PickedClip) -> some View {
        @Bindable var clip = clip
        return VStack(alignment: .leading, spacing: 4) {
            ClipPicture(clip: clip, maxHeight: 220)
                .clipShape(.rect(cornerRadius: 2))
            ClipStatus(clip: clip, soft: theme.soft)
            DescriptionField(subject: "video", text: $clip.alt)
                .font(theme.prose().italic())
                .frame(minHeight: 44)
            stampSentence(clip.stamp)
            RemoveSoundToggle(clip: clip, soft: theme.soft)
            StampControls(attachment: .clip(clip), editor: stampEditor, soft: theme.soft)
            let id = clip.id
            Button("Remove video", role: .destructive) { remove(id) }
                .font(theme.apparatus)
                .frame(minHeight: 44)
        }
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    private func remove(_ id: UUID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].cancel()
        attachments.remove(at: index)
    }

    /// Reads and writes the photo by its id, never its place in a list that may have changed.
    private func binding(_ photo: PickedPhoto) -> Binding<PickedPhoto> {
        Binding(get: { photos.first { $0.id == photo.id } ?? photo }, set: { new in updatePhoto(photo.id) { $0 = new } })
    }

    private var stampEditor: StampEditor {
        var editor = StampEditor(update: updateStamp)
        editor.findPlace = { stamp in
            var location: CLLocation?
            if stamp.usesPhoneLocation {
                do { location = try await CurrentLocation.once() }
                catch CurrentLocation.Failure.refused { return (.failed("Location access is off. Allow it in Settings."), nil) }
                catch { return (.failed("Couldn't get your location"), nil) }
            } else if let coordinate = stamp.metadata.coordinate {
                location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            }
            guard let location else { return (.failed(PlaceLookup.noName), nil) }
            #if DEBUG
            // UI tests answer for themselves; `-realPlaces` asks Apple even with fixtures.
            if LaunchFlags.has(LaunchFlags.useFixtures), !LaunchFlags.has(LaunchFlags.realPlaces) {
                return (.found("Santa Monica, CA"), location)
            }
            #endif
            guard let name = await PlaceLookup.name(for: location) else { return (.failed(PlaceLookup.noName), nil) }
            return (.found(name), location)
        }
        return editor
    }

    private func updateStamp(_ id: UUID, _ change: (inout DateStamp) -> Void) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].restamp(change)
    }

    private func updatePhoto(_ id: UUID, _ change: (inout PickedPhoto) -> Void) {
        guard let index = attachments.firstIndex(where: { $0.id == id }), case .photo(var photo) = attachments[index] else { return }
        change(&photo)
        attachments[index] = .photo(photo)
    }

    /// What to say under a taken photo, and the identifier the note is found by. A refusal or failed write is a warning;
    /// a saved original is a confirmation, which also says when a stamped copy is still to come.
    private func savedNote(_ photo: PickedPhoto) -> (id: String, words: String)? {
        switch photo.taken?.originalSaved {
        case nil: nil
        case .refused?: ("photoCopyNote", PhotoLibrary.originalRefusedNote)
        case .failed?: ("photoCopyNote", PhotoLibrary.originalFailedNote)
        case .saved?: ("photoSavedNote", photo.stamp.isOn ? "Saved to Photos. The stamped copy goes beside it when you post." : "Saved to Photos.")
        }
    }

    /// Saved once the post is out, so a send that failed and is tried again saves one copy.
    /// What to say when a copy didn't reach Photos.
    private static func saveStampedCopies(_ photos: [PickedPhoto]) async -> String? {
        var note: String?
        for photo in photos {
            guard let taken = photo.taken, let drawing = photo.stamp.drawing else { continue }
            switch await PhotoLibrary.addStampedCopy(of: taken.original, stamp: drawing, takenAt: photo.stamp.metadata.date,
                                                     location: photo.stamp.placeName == nil ? nil : photo.stamp.location) {
            case .saved: break
            case .refused: note = PhotoLibrary.refusedNote
            case .failed: note = PhotoLibrary.copyFailedNote
            }
        }
        return note
    }

    /// Reads the picks in the order picked, adds them after the photos already here, and clears the picker.
    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty, !importing else { return }
        error = nil
        importing = true
        importTask = Task {
            defer { importing = false }
            let (added, failed) = await Self.prepare(items) { try await $0.loadTransferable(type: Data.self) }
            guard !Task.isCancelled else { return }
            attachments += added.prefix(max(0, room)).map(Attachment.photo)
            pickedItems = []
            if failed { error = "Couldn't use some of those photos." }
        }
    }

    /// One photo after another, never side by side, so only one full-size picture is unpacked at a time.
    /// Cancelled, it stops before the next.
    static func prepare<Item>(_ items: [Item], load: (Item) async throws -> Data?) async -> (photos: [PickedPhoto], failed: Bool) {
        var photos: [PickedPhoto] = []
        var failed = false
        for item in items where !Task.isCancelled {
            do {
                guard let data = try await load(item) else { throw PhotoPrep.Failure.unreadable }
                photos.append(try await PickedPhoto.made(from: data, stamp: .remembered))
            } catch {
                failed = true
            }
        }
        return (photos, failed)
    }

    private func addVideos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        error = nil
        for item in items.prefix(max(0, room)) {
            attachments.append(.clip(PickedClip(load: { started in
                try await withCheckedThrowingContinuation { waiting in
                    started(item.loadTransferable(type: PickedMovie.self) { result in
                        waiting.resume(with: result.flatMap { $0.map { .success($0.file) } ?? .failure(ClipPrep.Failure.unreadable) })
                    })
                }
            }, stamp: .remembered)))
        }
        pickedVideos = []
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

    private func post() {
        // A tap already queued can arrive after the button was disabled.
        guard !importing, !attachments.contains(where: \.blocksPosting) else { return }
        guard let target, let poster = model.poster(for: target) else {
            error = "This phone isn't connected to that blyg any more. Connect it again in Your blygs."
            return
        }
        let title = model.blyg(target)?.title ?? "the blyg"
        let draft = draft
        let sent = photos
        let quote = passage.flatMap { words in quoteSubscription.map { ReplyQuote(subscriptionId: $0, passage: words, wordsAbove: wordsAbove) } }
        guard step == nil else { return } // one of those taps, with the first still sending
        error = nil
        step = .creating
        Task {
            do throws(PostFailure) {
                _ = try await poster.post(draft, replyTo: replyTo, quote: quote, unfinished: unfinished) { newStep in
                    await MainActor.run { step = newStep }
                }
                let note = await Self.saveStampedCopies(sent)
                PostTarget.lastUsed = target
                // While the note is up, `step` stays set so Post can't send the same post twice.
                if let note {
                    copyNote = note
                } else {
                    step = nil
                    dismiss()
                }
                await model.refreshAfterPosting(from: target)
            } catch {
                step = nil
                self.error = quote != nil ? Self.describeQuoting(error) ?? Poster.describe(error, blygTitle: title)
                                          : Poster.describe(error, blygTitle: title)
            }
        }
    }
}
