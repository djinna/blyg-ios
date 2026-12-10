import SwiftUI

// The Watch app compiles Shared/Posting too, and has neither picker style; only the app and the share sheet size photos.
#if os(iOS)

/// "Size: Full · Medium · Small" under a photo. The segments don't fit at the accessibility text sizes, so there it
/// becomes a menu.
struct PhotoSizePicker: View {
    @Binding var size: PhotoSize
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // A Picker's own menu style insets its label from the leading edge, unlike everything around it.
                Menu {
                    ForEach(PhotoSize.allCases, id: \.self) { option in Button(option.label) { size = option } }
                } label: {
                    HStack { Text(size.label); Image(systemName: "chevron.up.chevron.down") }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
        .accessibilityLabel("Photo size")
        .accessibilityIdentifier("photoSize")
        .accessibilityHint("How wide the photo shows in the post")
    }

    private var picker: some View {
        Picker("Size", selection: $size) {
            ForEach(PhotoSize.allCases, id: \.self) { Text($0.label).tag($0) }
        }
    }
}

/// What decides when to ask a blyg whether it bakes photo widths: only with photos, and again for another blyg.
struct SizeProbe: Hashable {
    var target: URL?
    var hasPhotos: Bool
}

/// Gives its one child `fraction` of the width offered, at the leading edge. `containerRelativeFrame` here sent the
/// app into a layout loop inside the composer's scroll view.
private struct LeadingFraction: Layout {
    var fraction: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite else { return child.sizeThatFits(proposal) }
        let size = child.sizeThatFits(ProposedViewSize(width: width * fraction, height: proposal.height))
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width * fraction, height: bounds.height))
    }
}

extension View {
    /// A photo's preview at its chosen share of the width, its left edge where it was at full width.
    func photoPreviewSize(_ size: PhotoSize, maxHeight: CGFloat) -> some View {
        LeadingFraction(fraction: size.fraction) {
            self.frame(maxHeight: maxHeight * size.fraction)
        }
    }
}
#endif
