import SwiftUI

/// A post's picture in its row: the top 180 points of it, across the whole row. Not `AsyncImage`, which unpacks every picture
/// at full size and downloads it again each time its row comes back.
struct RowPicture: View {
    let url: URL
    var loader = PictureLoader.shared
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale
    @State private var shown: (url: URL, picture: RowImage)?
    /// The row's width, known once it has been laid out.
    @State private var width: CGFloat = 0

    private struct Wanted: Equatable {
        var url: URL
        var width: Int
    }

    var body: some View {
        Group {
            if let picture = shown.flatMap({ $0.url == url ? $0.picture : nil }) ?? loader.inMemory(url) {
                Image(uiImage: picture.image).resizable().scaledToFill()
            } else {
                // The room most pictures take, so the row doesn't jump when this one loads.
                theme.sunk.frame(height: 180)
            }
        }
        // Crop from the top: a tall screenshot cropped from its middle starts mid-sentence.
        .frame(maxWidth: .infinity, maxHeight: 180, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Wanted(url: url, width: Int((width * scale).rounded(.up)))) {
            let pixels = Int((width * scale).rounded(.up))
            guard pixels > 0 else { return }
            await loader.load(url, width: pixels) { shown = (url, $0) }
        }
    }
}
