import SwiftUI

// The Watch app compiles Shared/Posting too, and posts no photos or videos.
#if os(iOS)

/// Where a photo or video is described. The hint is a text of its own, because a field keeps its hint to one line and cuts
/// it off on a narrow screen or at a large text size.
struct DescriptionField: View {
    /// "photo" or "video"
    let subject: String
    @Binding var text: String
    @FocusState private var focused: Bool

    private var hint: String { "Describe the \(subject) for people who can't see it" }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(hint)
                    .foregroundStyle(Color(uiColor: .placeholderText)) // a field's own hint color
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { focused = true } // the field covers only its first line
                    .accessibilityHidden(true)
            }
            TextField("", text: $text, axis: .vertical)
                .focused($focused)
                .accessibilityLabel(hint)
        }
    }
}
#endif
