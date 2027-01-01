import Foundation

/// What the composer (or the Share extension) hands over to publish.
nonisolated struct PostDraft: Sendable, Equatable {
    var text: String = ""
    var link: URL?
    var linkTitle: String = ""
    /// Photos and clips, in the order picked; each becomes one image line, in that order.
    var photos: [MediaUpload] = []

    /// With `allowed` false every photo goes at full width: a blyg that doesn't bake `{width=N%}` would print it as text.
    func sizing(_ allowed: Bool) -> PostDraft {
        guard !allowed else { return self }
        var plain = self
        for index in plain.photos.indices { plain.photos[index].size = .full }
        return plain
    }

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && link == nil && photos.isEmpty
    }
}

/// How wide a photo shows in a post. Spec 0.4 §16.10 writes it as `{width=N%}` straight after the image line;
/// Studio's own picker offers these three.
nonisolated enum PhotoSize: String, CaseIterable, Sendable, Equatable {
    case full, medium, small

    var label: String {
        switch self {
        case .full: "Full"
        case .medium: "Medium"
        case .small: "Small"
        }
    }

    /// How much of the post's width the photo takes, for the preview under the picker.
    var fraction: Double {
        switch self {
        case .full: 1
        case .medium: 0.66
        case .small: 0.33
        }
    }

    /// Nothing for full: a photo with no size already fills the post.
    var attribute: String {
        switch self {
        case .full: ""
        case .medium: "{width=66%}"
        case .small: "{width=33%}"
        }
    }
}

nonisolated enum PostLimits {
    /// Most photos and clips in one post: the approved cap. Studio 0.65.0 took 25 uploads to one draft and refused a file over
    /// 5 MB, so at least four fit; no per-post count limit was seen, and the lower of the two is this.
    static let maxPhotos = 4
}

nonisolated enum PostStep: Sendable, Equatable {
    case creating
    /// `number` of `total`, counting from 1.
    case uploadingPhoto(number: Int, total: Int)
    case uploadingVideo(number: Int, total: Int)
    case publishing

    var label: String {
        switch self {
        case .creating: "Sending…"
        case .uploadingPhoto(let number, let total): total > 1 ? "Uploading photo \(number) of \(total)" : "Uploading photo…"
        case .uploadingVideo(let number, let total): total > 1 ? "Uploading video \(number) of \(total)" : "Uploading video…"
        case .publishing: "Publishing…"
        }
    }
}

nonisolated enum PostFailure: Error, Equatable {
    /// Nothing reached the blyg.
    case notPosted(StudioError)
    /// A draft exists in Studio (with this id) but wasn't published: finish it there.
    case draftSaved(id: String, StudioError)
    /// An earlier try at publishing got no answer, and this one failed before that was settled.
    case mayBePublic(StudioError)
    /// The post has been published, and something was done to it in Studio as well. Nothing was posted now.
    case alreadyPublished
    case transport(String)
}

nonisolated enum LinkCheck {
    /// True when a link's #fragment looks like a key rather than a place on the page: long and random-looking.
    /// End-to-end encrypted invites (chats, drawings, file shares) carry their key there, and posting the link publishes the key.
    static func fragmentLooksSecret(_ url: URL?) -> Bool {
        guard let fragment = url?.fragment(percentEncoded: false), fragment.count >= 16 else { return false }
        let runs = fragment.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        return runs.contains { run in
            run.count >= 16 && run.contains(where: \.isNumber) && run.contains(where: \.isUppercase) && run.contains(where: \.isLowercase)
        }
    }

    static let secretWarning = "The part of this link after # looks like a key. Posting it makes it public, and anyone could open what it unlocks."
}

nonisolated enum PostMarkdown {
    /// The fragment's markdown: the author's text, then the link on its own paragraph.
    static func compose(_ draft: PostDraft) -> String {
        var parts: [String] = []
        let text = LineBreaks.keep(completingLinks(in: draft.text.trimmingCharacters(in: .whitespacesAndNewlines)))
        if !text.isEmpty { parts.append(text) }
        if let link = draft.link {
            let title = draft.linkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            // `[text](url)`, or `<url>` with no title. Never `[url]()`: an empty target links to the blyg's own home page.
            parts.append(title.isEmpty ? "<\(link.absoluteString)>" : "[\(escape(title))](\(link.absoluteString))")
        }
        return parts.joined(separator: "\n\n")
    }

    /// `[words](www.example.com)` with the `https://` it lacks: without it, the link goes to a page of that name on the blyg
    /// itself. Code is left as typed, and so is text that quotes a post by a `![[id]]` line, whose words must match the post's.
    static func completingLinks(in text: String) -> String {
        guard !text.contains("![[") else { return text }
        return text.replacing(#/(?s)(`+).*?\1|\]\(<?(?=(?i)www\.)/#) { match in
            match.output.1 == nil ? match.output.0 + "https://" : match.output.0
        }
    }

    /// An image line pointing at uploaded media, origin-relative when it lives under the blyg
    /// (spec §5.2: an origin-relative spelling follows the blyg if it moves).
    static func image(alt: String, mediaURL: String, origin: URL, size: PhotoSize = .full) -> String {
        var target = mediaURL
        if mediaURL.hasPrefix(origin.absoluteString) { target = String(mediaURL.dropFirst(origin.absoluteString.count)) }
        // No space before the brace: with one, Studio prints the braces as text.
        return "![\(escape(alt))](\(target))\(size.attribute)"
    }

    /// A clip's line keeps the whole address Studio returned, as Studio's own editor writes it. Studio shows the clip's still
    /// only when the address it renders has `/media/` in it, which the origin-relative spelling lacks (0.86.0, `posterUrl`).
    static func clip(alt: String, mediaURL: String) -> String { "![\(escape(alt))](\(mediaURL))" }

    static func escape(_ text: String) -> String {
        var out = ""
        for char in text {
            if "\\[]*_`<>".contains(char) { out.append("\\") }
            out.append(char == "\n" ? " " : char)
        }
        return out
    }
}

/// Publishes a draft through Studio's owner API: create, attach each photo in order, put them in the text, publish.
/// Each step sends the revision the previous one returned, so a concurrent edit in Studio is a conflict, not a lost update.
nonisolated struct Poster: Sendable {
    let client: StudioClient
    let origin: URL

    struct Result: Sendable, Equatable {
        var id: String
        var version: Int
    }

    /// With a `quote` (only with `replyTo`), Studio makes the draft and writes the quote; the author's words,
    /// link and photos then go above or below it in one update, before publishing.
    /// `unfinished` remembers how far a failed try got, so the same post tapped again carries on; without it, every try starts again.
    func post(_ draft: PostDraft, replyTo: ReplyTarget? = nil, quote: ReplyQuote? = nil, unfinished: UnfinishedPost? = nil,
              step: @Sendable (PostStep) async -> Void = { _ in }) async throws(PostFailure) -> Result {
        await step(.creating)
        let quote = replyTo == nil ? nil : quote
        let post = UnfinishedPost.Post(api: client.api, origin: origin, draft: draft, replyTo: replyTo, quote: quote)
        var sent: UnfinishedPost.Sent
        if let earlier = await unfinished?.sent(for: post) {
            switch try await standing(of: earlier) {
            case .unchanged: sent = earlier
            case .published(let result): return result
            case .startAgain: sent = try await create(draft, replyTo: replyTo, quote: quote)
            }
        } else {
            sent = try await create(draft, replyTo: replyTo, quote: quote)
        }
        await unfinished?.keep(sent, for: post)

        var publishing = false
        do {
            for (index, photo) in draft.photos.enumerated().dropFirst(sent.lines.count) {
                let number = index + 1, total = draft.photos.count
                await step(photo.isClip ? .uploadingVideo(number: number, total: total) : .uploadingPhoto(number: number, total: total))
                let media: StudioMedia
                do {
                    media = try await client.uploadMedia(photo, itemId: sent.id, expectedRevision: sent.revision)
                } catch let error as StudioError where photo.isClip && [413, 415].contains(error.status) {
                    throw Self.clipRefusal(error)
                }
                sent.revision = media.revision ?? sent.revision
                sent.lines.append(photo.isClip ? PostMarkdown.clip(alt: photo.alt, mediaURL: media.url) : PostMarkdown.image(alt: photo.alt, mediaURL: media.url, origin: origin, size: photo.size))
                await unfinished?.keep(sent, for: post)
            }
            if !sent.isWhole {
                if let quote {
                    // The photos stay with the author's words, on their side of the quote.
                    let own = ([PostMarkdown.compose(draft)] + sent.lines).filter { !$0.isEmpty }.joined(separator: "\n\n")
                    let markdown = QuoteBody.join(own: own, quoteBlock: sent.contentMd, wordsAbove: quote.wordsAbove)
                    sent.revision = try await client.updateItem(id: sent.id, contentMd: markdown, expectedRevision: sent.revision).revision
                } else if !sent.lines.isEmpty {
                    var markdown = sent.contentMd
                    if !markdown.isEmpty { markdown += "\n\n" }
                    markdown += sent.lines.joined(separator: "\n\n")
                    sent.revision = try await client.updateItem(id: sent.id, contentMd: markdown, expectedRevision: sent.revision).revision
                }
                sent.isWhole = true
                await unfinished?.keep(sent, for: post)
            }
            await step(.publishing)
            publishing = true
            let published = try await client.publishItem(id: sent.id, expectedRevision: sent.revision)
            return Result(id: sent.id, version: Int(published.version))
        } catch {
            let failure = Self.failure(error, sent: sent, publishing: publishing)
            if case .transport = failure { // only a publish without an answer
                sent.mayBePublic = true
                await unfinished?.keep(sent, for: post)
            }
            throw failure
        }
    }

    private func create(_ draft: PostDraft, replyTo: ReplyTarget?, quote: ReplyQuote?) async throws(PostFailure) -> UnfinishedPost.Sent {
        do {
            let created: StudioItem
            if let replyTo, let quote {
                // Studio checks the passage against the copy it holds now, so a passage it can't find posts nothing.
                created = try await client.createResponse(subscriptionId: quote.subscriptionId, remoteId: replyTo.id,
                                                          selection: quote.passage)
            } else {
                // A reply is a thread with stubOf; Studio refuses stubOf on a fragment.
                created = try await client.createItem(contentMd: PostMarkdown.compose(draft),
                                                      kind: replyTo == nil ? "fragment" : "thread", replyTo: replyTo)
            }
            return UnfinishedPost.Sent(id: created.id, contentMd: created.contentMd, revision: created.revision)
        } catch {
            throw Self.failure(error, draftId: nil)
        }
    }

    private enum Standing {
        /// As the app left it, or no way to tell and Studio's own check of the revision decides.
        case unchanged
        /// The lost answer to publishing was a yes.
        case published(Result)
        /// Changed or deleted in Studio: it's left alone, and the post gets a new draft.
        case startAgain
    }

    /// Asks Studio about an earlier try's draft before anything more is sent.
    private func standing(of sent: UnfinishedPost.Sent) async throws(PostFailure) -> Standing {
        let item: StudioItem
        do {
            item = try await client.getItem(id: sent.id)
        } catch {
            let studio = error as? StudioError
            switch studio?.status {
            case 404 where studio?.code == "not-found": return .startAgain // Studio's own words, not a page from something in between
            // A token without the read permission can still post. A draft that may be out is never sent twice, though:
            // publishing it again at the same revision does nothing if it went through.
            case 403: return sent.isWhole ? .unchanged : .startAgain
            default: throw Self.failure(error, sent: sent, publishing: false)
            }
        }
        if item.status == "draft" { return item.revision == sent.revision ? .unchanged : .startAgain }
        // Public by one change since the whole post was there: that change was publishing it, as written.
        guard item.status == "public", sent.isWhole, item.revision == sent.revision + 1 else { throw .alreadyPublished }
        return .published(Result(id: item.id, version: Int(item.version)))
    }

    /// Once a publish has gone unanswered, no later failure can say that only a draft was saved.
    private static func failure(_ error: Error, sent: UnfinishedPost.Sent, publishing: Bool) -> PostFailure {
        let failure = failure(error, draftId: sent.id, publishing: publishing)
        guard sent.mayBePublic, case .draftSaved(_, let studio) = failure else { return failure }
        return .mayBePublic(studio)
    }

    /// A draft exists. Before publishing, any failure leaves it unpublished, so the recovery hint holds for a
    /// transport error too. A publish whose answer was lost or came back as a gateway timeout may have gone through,
    /// so that is reported as unconfirmed, never as a saved draft.
    private static func failure(_ error: Error, draftId: String?, publishing: Bool = false) -> PostFailure {
        guard let studio = error as? StudioError else {
            if publishing { return .transport(Self.unconfirmed("the connection failed or the answer couldn't be read")) }
            if let draftId, !publishing { return .draftSaved(id: draftId, StudioError(status: 0, code: "transport", message: "Couldn't reach the blyg: \(error.localizedDescription).")) }
            return .transport(error.localizedDescription)
        }
        // A gateway that gave up on the publish request doesn't say whether Studio finished it.
        if publishing, [502, 503, 504].contains(studio.status) {
            return .transport(Self.unconfirmed("the answer to publishing was \(studio.status)"))
        }
        if let draftId { return .draftSaved(id: draftId, studio) }
        return .notPosted(studio)
    }

    static let clipRefused = "clip-refused"

    /// Studio's own words say which it was: too big, clips turned off, or as many as the blyg holds.
    private static func clipRefusal(_ error: StudioError) -> StudioError {
        StudioError(status: error.status, code: clipRefused,
                    message: error.status == 415 ? "The blyg's Studio doesn't take video clips. It needs Studio 0.81.0 or later."
                        : "The blyg's Studio refused the video: \(error.message).")
    }

    private static func unconfirmed(_ why: String) -> String { "\(why), so the post may already be public. Check before posting again." }

    /// Words for the person posting. 401 and 403 mean the token, not the post.
    static func describe(_ failure: PostFailure, blygTitle: String) -> String {
        func reason(_ error: StudioError) -> String {
            if error.code == clipRefused { return error.message }
            if error.code == SignInKeeper.ended { return "Your sign-in to \(blygTitle) has ended. Open Blyglet, find it in Your blygs, tap ⓘ, and sign in again." }
            switch error.status {
            case 401: return "\(blygTitle) didn't accept the saved token. It may have expired (tokens last 30 days): make a new one in Studio → More → Client access and connect again."
            case 403: return "The token for \(blygTitle) can't do this. It needs the read, draft and publish permissions."
            case 409: return "The post changed in Studio while this was sending."
            case 413: return "The photo is too large for \(blygTitle)."
            case 415: return "\(blygTitle) doesn't accept that kind of photo."
            case 429: return "\(blygTitle) asked us to slow down. Try again in a minute."
            default: return error.message.isEmpty ? "\(blygTitle) answered \(error.status)." : error.message
            }
        }
        switch failure {
        case .notPosted(let error): return reason(error)
        case .draftSaved(_, let error): return reason(error) + " A draft was saved in Studio; you can finish it there."
        case .mayBePublic(let error): return reason(error) + " An earlier try may have gone through, so the post may already be public. Check before posting again."
        case .alreadyPublished: return "This post has already been published on \(blygTitle), so it wasn't posted again. You can see it in Studio."
        case .transport(let message): return "Couldn't reach \(blygTitle): \(message)"
        }
    }
}
