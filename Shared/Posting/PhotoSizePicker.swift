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
                picker.pickerStyle(.menu)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
        .accessibilityHint("How wide the photo shows in the post")
    }

    private var picker: some View {
        Picker("Size", selection: $size) {
            ForEach(PhotoSize.allCases, id: \.self) { Text($0.label).tag($0) }
        }
    }
}
#endif
