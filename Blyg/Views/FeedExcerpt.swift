import SwiftUI

/// A feed row's words. A `Text` can't indent or draw a bar beside part of itself, so a row with a quoted passage
/// is a stack of texts that share one line limit; any other row stays a single `Text`.
struct FeedExcerpt: View {
    let entry: TimelineEntry
    let lineLimit: Int
    @Environment(\.theme) private var theme

    var body: some View {
        if let styled = entry.styledExcerpt {
            let text = styled.coloringLinks(theme.pencil)
            if text.runs.contains(where: { $0[FeedQuoteAttribute.self] != nil }) {
                quoted(text.feedBlocks)
            } else {
                Text(text).lineLimit(lineLimit)
            }
        } else {
            Text(entry.excerpt).lineLimit(lineLimit)
        }
    }

    private func quoted(_ blocks: [FeedBlock]) -> some View {
        SharedLineLimit {
            // Only measured: as tall as the most lines a row shows.
            Text(Array(repeating: "x", count: lineLimit).joined(separator: "\n"))
                .hidden()
            ForEach(blocks.indices, id: \.self) { index in
                block(blocks[index])
            }
            Text("…")
            // Only measured too: each block at its full length, to know whether the one shown was cut short.
            ForEach(blocks.indices, id: \.self) { index in
                block(blocks[index]).lineLimit(nil).hidden()
            }
        }
        .lineLimit(lineLimit)
        .clipped()
    }

    @ViewBuilder private func block(_ block: FeedBlock) -> some View {
        if block.isQuote {
            Text(block.text)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { theme.rule.frame(width: 3) }
        } else {
            Text(block.text)
        }
    }
}

/// Stacks blocks of text within the height of its first subview. Its subviews are that ruler, the blocks, an
/// ellipsis, and the blocks again at full length. A block that would pass the height is truncated and one with no
/// room for a line is left out; the ellipsis says there's more when the last block shown doesn't say so itself,
/// and takes its line from the same height.
private struct SharedLineLimit: Layout {
    private let spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let height = arrange(width: width, subviews: subviews).map { $0.y + $0.size.height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let shown = arrange(width: bounds.width, subviews: subviews)
        for index in subviews.indices {
            if let place = shown.first(where: { $0.index == index }) {
                subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.minY + place.y),
                                      proposal: ProposedViewSize(width: bounds.width, height: place.size.height))
            } else {
                // A layout can't omit a subview; this one is put where the clipping hides it.
                subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.maxY + 10_000), proposal: .zero)
            }
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(index: Int, y: CGFloat, size: CGSize)] {
        let blocks = (subviews.count - 2) / 2
        guard blocks > 0 else { return [] }
        let open = ProposedViewSize(width: width, height: nil)
        let budget = subviews[0].sizeThatFits(open).height
        let ellipsis = subviews[blocks + 1].sizeThatFits(open)
        /// The blocks that fit in `height`, and whether an ellipsis has to say that some don't.
        func fit(_ height: CGFloat) -> (shown: [(index: Int, y: CGFloat, size: CGSize)], cut: Bool) {
            var shown: [(index: Int, y: CGFloat, size: CGSize)] = []
            var bottom: CGFloat = 0
            for index in 1...blocks {
                let y = shown.isEmpty ? 0 : bottom + spacing
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: max(height - y, 0)))
                // A `Text` never goes below one line, so a height past the limit means not even that fits.
                if let last = shown.last, y + size.height > height + 0.5 {
                    let full = subviews[blocks + 1 + last.index].sizeThatFits(open).height
                    return (shown, last.size.height + 0.5 >= full)
                }
                shown.append((index, y, size))
                bottom = y + size.height
            }
            return (shown, false)
        }
        let whole = fit(budget)
        guard whole.cut else { return whole.shown }
        // Again with a line kept back for the ellipsis, which the last block may now be short enough to say itself.
        var (shown, cut) = fit(budget - ellipsis.height)
        if cut, let last = shown.last { shown.append((blocks + 1, last.y + last.size.height, ellipsis)) }
        return shown
    }
}
