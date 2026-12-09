import SwiftUI

struct RootView: View {
    var model: WatchModel

    var body: some View {
        NavigationStack {
            switch model.stage {
            case .start: StartView(model: model)
            case .check: CheckView(model: model)
            case .posting:
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Posting to \(model.targetBlyg?.title ?? "your blyg")…").multilineTextAlignment(.center)
                }
            case .posted(let title):
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.tint)
                    Text("Posted to \(title)").multilineTextAlignment(.center)
                    Button("Done") { model.done() }
                }
            case .failed(let words):
                ScrollView {
                    VStack(spacing: 8) {
                        Text(words).font(.footnote)
                        Button("Try again") { model.post() }
                        Button("Back") { model.backToCheck() }
                    }
                }
            }
        }
    }
}

struct StartView: View {
    var model: WatchModel

    var body: some View {
        if model.blygs.isEmpty {
            ScrollView {
                VStack(spacing: 6) {
                    Image(systemName: "iphone").font(.title2)
                    Text(WatchWire.notConnected).font(.footnote)
                }
            }
            .navigationTitle("Blyglet")
        } else {
            VStack(spacing: 8) {
                TextFieldLink(prompt: Text("What's new?")) {
                    Label("New post", systemImage: "square.and.pencil")
                } onSubmit: { model.submit($0) }
                .buttonStyle(.borderedProminent)
                blygRow
            }
            .navigationTitle("Blyglet")
        }
    }

    @ViewBuilder private var blygRow: some View {
        if model.blygs.count > 1 {
            Picker("To", selection: Binding(get: { model.target ?? model.blygs[0].origin }, set: { model.choose($0) })) {
                ForEach(model.blygs) { Text($0.title).tag($0.origin) }
            }
        } else {
            Text("To \(model.targetBlyg?.title ?? "")").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct CheckView: View {
    var model: WatchModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("To \(model.targetBlyg?.title ?? "")").font(.footnote).foregroundStyle(.secondary)
                Text(model.text)
                Button("Post") { model.post() }.buttonStyle(.borderedProminent)
                TextFieldLink(prompt: Text("What's new?")) { Text("Edit") } onSubmit: { model.submit($0) }
            }
        }
    }
}
