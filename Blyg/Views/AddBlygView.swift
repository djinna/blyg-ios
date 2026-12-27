import SwiftUI

/// Adds a blyg to read. With `mine`, it's the person's own blyg, and `added` hands it on to be connected.
struct AddBlygView: View {
    var mine = false
    var added: (URL) -> Void = { _ in }
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?
    /// A blyg one domain up, when nothing answered at the address typed (`LibraryModel.nearby`). Offered, never followed unasked.
    /// `host` is the one that didn't answer, kept as it was when asked: the field may be edited after.
    @State private var nearby: (host: String, found: Resolver.Resolved)?
    /// blygger.com's directory, fetched once the first two characters are typed (`LibraryModel.directory`).
    @State private var directory = DirectoryState.idle
    /// With a Studio as the source: what it found at the address, shown before anything is followed.
    @State private var match: LibraryModel.StudioMatch?
    @State private var needsManage = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("blyg.example.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit(add)
                        .accessibilityIdentifier("blygAddressField")
                } header: {
                    Text("Address")
                } footer: {
                    Text(mine ? "Your blyg's address. Next, you'll paste a token from its Studio so this phone can post to it."
                              : "A blyg's address, a link to one of its posts, or an RSS or Atom feed. Reading needs no account.")
                }
                if let (host, found) = nearby {
                    let there = BlygURL.short(found.origin.absoluteString)
                    let title = found.manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Section {
                        Text("Nothing answers at \(host). There's a blyg at \(there)\(title.isEmpty ? "" : ": \(title)").")
                        Button("Add \(there)") {
                            address = found.origin.absoluteString
                            add()
                        }
                        .accessibilityIdentifier("addNearbyButton")
                    }
                }
                if let match {
                    let found = match.found
                    Section {
                        Text("Your Studio found \(found.isFeed ? "a plain feed" : found.isHopper ? "one list of a blyg's posts" : "a blyg"): \(found.title ?? found.feedUrl ?? match.address).")
                            .accessibilityIdentifier("studioFound")
                        Button("Follow it in my Studio") { follow(match) }.accessibilityIdentifier("studioFollowButton").disabled(busy)
                    } footer: {
                        Text("Your Studio follows it on all your devices.")
                    }
                }
                if needsManage, let studio = model.studio?.origin { Section { ManageMissing(studio: studio) } }
                if address.trimmingCharacters(in: .whitespacesAndNewlines).count >= Directory.minimumQuery {
                    matches
                }
                if let error {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(nearby == nil ? .red : .secondary) // with a blyg offered, the trail is a detail
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(mine ? "Your blyg" : "Add a blyg")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Add", action: add)
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("confirmAddButton")
                    }
                }
            }
            .onAppear {
                focused = true
                #if DEBUG
                if let text = LaunchFlags.value(after: LaunchFlags.addAddress) {
                    address = text
                    loadDirectory()
                    if LaunchFlags.has(LaunchFlags.submitAdd) { add() }
                }
                #endif
            }
            .onChange(of: address) { _, text in
                match = nil
                needsManage = false
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= Directory.minimumQuery { loadDirectory() }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    /// Blygs whose title, author or address match what's typed: from the directory, and those followed already.
    private var results: [Directory.Listing] {
        let followed = model.followedListings
        let listed = directory.listings ?? []
        let known = Set(listed.map(\.origin))
        return Directory.search(address, in: listed + followed.filter { !known.contains($0.origin) })
            .filter { $0.origin != nearby?.found.origin }
    }

    @ViewBuilder private var matches: some View {
        let following = model.readsFromStudio ? model.studioFollowed
                                              : Set(model.library.blygs.map(\.origin))
        let results = self.results
        let isName = Directory.isName(address)
        if !results.isEmpty || isName {
            Section {
                ForEach(results) { listing in
                    Button {
                        address = listing.origin.absoluteString
                        add()
                    } label: {
                        ListingRow(listing: listing, following: following.contains(listing.origin))
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("directoryResult")
                }
                if results.isEmpty, case .loaded = directory {
                    Text("No listed blyg matches “\(address.trimmingCharacters(in: .whitespacesAndNewlines))”. Not every blyg is listed: if you know its address, type that.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Blygs")
            } footer: {
                switch directory {
                case .idle, .loading:
                    Text("Searching the blygger.com directory…")
                case .failed:
                    Text("Couldn't reach the blygger.com directory, so this is only the blygs you follow. You can still type an address.")
                case .loaded:
                    Text("From the blygger.com directory, where blygs choose to be listed, and the blygs you follow. What you type stays on this phone.")
                }
            }
        }
    }

    private func loadDirectory() {
        switch directory {
        case .idle: break
        case .loading, .loaded, .failed: return
        }
        directory = .loading
        Task {
            do { directory = .loaded(try await model.directory()) } catch { directory = .failed }
        }
    }

    private func add() {
        guard !busy, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        error = nil
        nearby = nil
        let typed = address
        // "sam" would be https://sam/, never a public blyg: it's a name to search, not an address.
        // With no match, the list already says so.
        if Directory.isName(typed) {
            error = results.isEmpty ? nil : "Pick a blyg from the list, or type its address, like example.com/blyg/."
            return
        }
        if !mine && model.readsFromStudio { return lookUp(typed) }
        busy = true
        Task {
            do {
                added(mine ? try await model.addToConnect(typed) : try await model.add(typed))
                dismiss()
            } catch {
                if let found = await model.nearby(typed, after: error) {
                    nearby = (BlygURL.candidateOrigin(from: typed)?.host() ?? BlygURL.short(typed), found)
                }
                self.error = LibraryModel.describe(error)
            }
            busy = false
        }
    }

    /// Asks the Studio what's at `typed`. An answer for an address no longer in the field isn't shown: it would be offered beside
    /// another.
    private func lookUp(_ typed: String) {
        match = nil
        askStudio {
            do {
                let found = try await model.studioFollowPreview(typed)
                if address == typed { match = found }
            } catch where address != typed {}
        }
    }

    /// Follows what the Studio was asked about and the person saw. The only way anything is followed there from here.
    private func follow(_ match: LibraryModel.StudioMatch) {
        askStudio {
            try await model.studioFollow(match)
            dismiss()
        }
    }

    private func askStudio(_ ask: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do {
                try await ask()
            } catch FollowFailure.needsManage {
                needsManage = true
            } catch {
                self.error = StudioFollowText.describe(error)
            }
            busy = false
        }
    }
}

/// Where the directory search is: fetched once per sheet; a failure leaves the blygs followed already.
enum DirectoryState {
    case idle, loading, failed
    case loaded([Directory.Listing])

    var listings: [Directory.Listing]? {
        if case .loaded(let listings) = self { return listings }
        return nil
    }
}

/// One search result: its title, then its address and author, and when it last posted, if the directory says.
private struct ListingRow: View {
    let listing: Directory.Listing
    let following: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(listing.title)
                    .foregroundStyle(.primary)
                Text([BlygURL.short(listing.origin.absoluteString), listing.author].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let lastPost = listing.lastPost {
                    Text("Last post \(lastPost, format: .relative(presentation: .named))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if following {
                Text("Following")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
