import SwiftUI

/// The people the word being typed could name, in one scrolling row above the keyboard.
struct MentionBar: View {
    @Environment(\.theme) private var theme

    let people: [StudioContact]
    let pick: (StudioContact) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(people, id: \.handle) { person in
                    Button { pick(person) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("@\(person.handle)").font(.headline).foregroundStyle(theme.pencil)
                            Text(person.name).font(theme.apparatus).foregroundStyle(theme.soft)
                        }
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 2)
                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(theme.rule) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mention \(person.name), @\(person.handle)")
                    .accessibilityIdentifier("mentionSuggestion")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        // Capped like a keyboard's own rows: at the largest sizes it would otherwise cover the text being typed.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.never)
        .background(theme.page)
        .overlay(alignment: .top) { theme.rule.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mentionBar")
    }
}
