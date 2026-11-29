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
                              : "A blyg's address, a link to one of its posts, or its feed. Reading needs no account.")
                }
                if let (host, found) = nearby {
                    let there = Self.shortAddress(found.origin.absoluteString)
                    let title = found.manifest.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Section {
                        Text("Nothing answers at \(host). There's a blyg at \(there)\(title.isEmpty ? "" : ": \(title)").")
                        Button("Add \(there)") {
                            address = found.origin.absoluteString
                            add()
                        }
                        .accessibilityIdentifier("addNearbyButton")
                    } header: {
                        Text("Did you mean")
                    }
                }
                if let error {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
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
            .onAppear { focused = true }
            .interactiveDismissDisabled(busy)
        }
    }

    private func add() {
        guard !busy, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        error = nil
        nearby = nil
        let typed = address
        Task {
            do {
                added(try await model.add(typed))
                dismiss()
            } catch {
                if let found = await model.nearby(typed, after: error) {
                    nearby = (BlygURL.candidateOrigin(from: typed)?.host() ?? Self.shortAddress(typed), found)
                }
                self.error = LibraryModel.describe(error)
            }
            busy = false
        }
    }

    /// An address as a person would say it: no scheme, no trailing slash.
    static func shortAddress(_ text: String) -> String {
        var short = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where short.lowercased().hasPrefix(scheme) { short.removeFirst(scheme.count) }
        if short.hasSuffix("/") { short.removeLast() }
        return short
    }
}
