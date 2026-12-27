import SwiftUI

// The Watch app compiles Shared/Posting too, and posts no clips.
#if os(iOS)

/// A clip's frame, with a play mark so it isn't taken for a photo.
struct ClipPicture: View {
    let clip: PickedClip
    let maxHeight: CGFloat

    var body: some View {
        if let picture = clip.picture {
            picture.resizable().scaledToFit()
                .overlay {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 44))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.45))
                }
                .frame(maxHeight: maxHeight)
                .accessibilityHidden(true)
        }
    }
}

/// Under a clip, its sound is public unless it's removed here.
struct RemoveSoundToggle: View {
    let clip: PickedClip
    var soft = Color.secondary

    var body: some View {
        if let source = clip.source {
            Toggle(isOn: Binding(get: { clip.removesSound }, set: { clip.setRemovesSound($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove sound")
                    Text(!source.hasSound ? "This video has no sound" : clip.removesSound ? "Posts without its sound" : "Posts with its sound")
                        .foregroundStyle(soft)
                }
            }
            .disabled(!source.hasSound)
            .font(.footnote)
            .frame(minHeight: 44)
            .accessibilityIdentifier("removeSound")
        }
    }
}

/// How a clip's conversion is going, or the length and size it will post at, or why it can't.
struct ClipStatus: View {
    let clip: PickedClip
    var soft = Color.secondary

    var body: some View {
        status.font(.footnote).accessibilityIdentifier("clipStatus")
    }

    @ViewBuilder private var status: some View {
        switch clip.status {
        case .reading(let done?): working("Getting the video… \(Int(done * 100))%")
        case .reading(nil): working("Reading the video…")
        case .converting: working("Converting the video…")
        case .ready(let made): Text(made.label).foregroundStyle(soft).monospacedDigit()
        case .failed(let why): Text(why).foregroundStyle(.red)
        }
    }

    private func working(_ words: String) -> some View {
        HStack(spacing: 6) {
            ProgressView()
            Text(words).foregroundStyle(soft).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
