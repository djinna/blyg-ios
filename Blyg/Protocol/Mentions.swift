import Foundation

/// Finding the `@` word being typed, who it could name, and writing the pick. Studio does the rest at publish:
/// a handle in its address book becomes a link, and any other word stays as typed.
nonisolated enum Mentions {
    struct Query: Equatable {
        /// The whole word, `@` included, also past the cursor: what a pick replaces.
        var word: Range<String.Index>
        /// What's typed between the `@` and the cursor.
        var letters: String
    }

    /// The `@` word the cursor is in or just after, or nil. `cursor` may be left over from an earlier text.
    static func query(in text: String, cursor: String.Index) -> Query? {
        guard cursor <= text.endIndex, let cursor = String.Index(cursor, within: text) else { return nil }
        var start = cursor
        while start > text.startIndex, isWordCharacter(text[text.index(before: start)]) { start = text.index(before: start) }
        guard start < cursor, start > text.startIndex else { return nil }
        let at = text.index(before: start)
        guard text[at] == "@", at == text.startIndex || !blocksMention(text[text.index(before: at)]) else { return nil }
        var end = cursor
        while end < text.endIndex, isWordCharacter(text[end]) { end = text.index(after: end) }
        guard !runsOn(text[end...]) else { return nil }
        return Query(word: at..<end, letters: String(text[start..<cursor]))
    }

    /// Letters of any script, so a name can be typed as it's written; a handle itself is ASCII.
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "-"
    }

    /// Studio leaves an `@` alone after these (emails, `/@name` paths, `@a@b`): its `AT_HANDLE` pattern.
    private static func blocksMention(_ before: Character) -> Bool {
        (before.isASCII && (before.isLetter || before.isNumber)) || "_@./:+-".contains(before)
    }

    /// Studio's other boundary, the same pattern: `@ada@example.org` and `@ada.example` are addresses, not mentions
    /// of ada, and a pick would split them. A full stop that ends a sentence is no such thing.
    private static func runsOn(_ rest: Substring) -> Bool {
        if rest.first == "@" { return true }
        guard rest.first == ".", let next = rest.dropFirst().first else { return false }
        return next == "_" || (next.isASCII && (next.isLetter || next.isNumber))
    }

    /// Those whose handle or name starts with the letters, then those who only hold them, ignoring case;
    /// each group in the book's order.
    static func suggestions(for letters: String, in book: [StudioContact]) -> [StudioContact] {
        func matches(_ person: StudioContact, _ options: String.CompareOptions) -> Bool {
            person.handle.range(of: letters, options: options) != nil || person.name.range(of: letters, options: options) != nil
        }
        let first = book.filter { matches($0, [.caseInsensitive, .anchored]) }
        let rest = book.filter { matches($0, .caseInsensitive) && !matches($0, [.caseInsensitive, .anchored]) }
        return first + rest
    }

    /// The text with the word replaced by `@handle` and a space (one already there is kept, not doubled),
    /// and where the cursor goes: after that space.
    static func insert(_ handle: String, at query: Query, in text: String) -> (text: String, cursor: String.Index) {
        let spaced = query.word.upperBound < text.endIndex && text[query.word.upperBound] == " "
        let before = String(text[..<query.word.lowerBound]) + "@" + handle
        let result = before + (spaced ? "" : " ") + text[query.word.upperBound...]
        let cursor = result.utf8.index(result.startIndex, offsetBy: before.utf8.count + 1)
        return (result, cursor)
    }
}
