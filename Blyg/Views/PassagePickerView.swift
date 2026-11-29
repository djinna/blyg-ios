import SwiftUI
import UIKit

/// Choose the words to quote from the post being replied to. The post is shown as its §2 text content, one line
/// per block, in a native text view you can select in but not edit, so the words chosen are words Studio can find.
struct PassagePickerView: View {
    let text: String
    let blygTitle: String
    let onChoose: (String) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""

    private var passage: String { selection.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("Select the words to quote. They're quoted exactly as \(blygTitle) wrote them.")
                    .font(theme.apparatus)
                    .foregroundStyle(theme.soft)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                SelectableText(text: text, font: Self.font(theme.appearance), color: UIColor(theme.ink),
                               tint: UIColor(theme.pencil), selection: $selection)
                    .padding(.horizontal, 19) // the text view's own 5-point inset brings the text to 24
                    .accessibilityIdentifier("passageText")
            }
            .background(theme.page)
            .navigationTitle("Quote a passage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Quote") {
                        onChoose(passage)
                        dismiss()
                    }
                    .disabled(passage.isEmpty)
                    .accessibilityIdentifier("usePassageButton")
                }
            }
        }
    }

    /// The composer's prose face, scaled with Dynamic Type.
    static func font(_ appearance: Appearance) -> UIFont {
        let body = UIFont.preferredFont(forTextStyle: .body)
        guard appearance == .studio, let serif = UIFont(name: "Iowan Old Style", size: 17) else { return body }
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: serif)
    }
}

/// A read-only `UITextView` that reports what's selected in it.
private struct SelectableText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let color: UIColor
    let tint: UIColor
    @Binding var selection: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 24, right: 0)
        view.delegate = context.coordinator
        return view
    }

    /// Sets the text only when it or its font changed. Every selection updates the binding, which calls this again,
    /// and setting the text clears the selection. (Comparing with `view.attributedText` doesn't work: the view hands
    /// back its text with attributes of its own added. Nor does comparing colors: `UIColor(Color)` is a new object
    /// each time, never equal to the last. The color follows light and dark by itself; the theme can't change while
    /// this sheet is open.)
    func updateUIView(_ view: UITextView, context: Context) {
        let shown = Coordinator.Shown(text: text, font: font)
        if context.coordinator.shown != shown {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = font.pointSize * 0.6
            style.lineSpacing = 2
            view.attributedText = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            context.coordinator.shown = shown
        }
        view.tintColor = tint
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator: NSObject, UITextViewDelegate {
        struct Shown: Equatable {
            var text: String
            var font: UIFont
        }
        var shown: Shown?
        var selection: Binding<String>
        init(selection: Binding<String>) { self.selection = selection }

        func textViewDidChangeSelection(_ view: UITextView) {
            let range = view.selectedRange
            selection.wrappedValue = range.length == 0 ? "" : (view.text as NSString).substring(with: range)
        }
    }
}
