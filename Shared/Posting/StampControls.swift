import CoreLocation
import SwiftUI

// The Watch app compiles Shared/Posting too, and posts no photos or videos.
#if os(iOS)

/// Changes one photo's or video's stamp in a list that may have changed by the time a place name arrives,
/// and remembers the corner and switch the person chose.
struct StampEditor {
    /// Runs the change on the stamp of the photo or video with this id, if it's still there.
    let update: (UUID, (inout DateStamp) -> Void) -> Void
    /// Answers for a stamp whose Place was just turned on.
    var findPlace: (DateStamp) async -> (DateStamp.Place, CLLocation?) = StampEditor.recordedPlace

    static func recordedPlace(_ stamp: DateStamp) async -> (DateStamp.Place, CLLocation?) {
        guard let coordinate = stamp.metadata.coordinate else { return (.failed(PlaceLookup.noName), nil) }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let name = await PlaceLookup.name(for: location) else { return (.failed(PlaceLookup.noName), nil) }
        return (.found(name), location)
    }

    func setStamp(_ on: Bool, _ id: UUID) {
        update(id) { $0.setOn(on) }
        PhotoStamp.remembered.isOn = on
    }

    func setCorner(_ corner: StampCorner, _ id: UUID) {
        update(id) { $0.setCorner(corner) }
        PhotoStamp.remembered.corner = corner
    }

    func setPlace(_ on: Bool, _ id: UUID) {
        var asked: DateStamp?
        update(id) { if $0.setPlace(on) { asked = $0 } }
        guard let asked else { return }
        let lookup = Task {
            // Withdrawn before it started: no location fix, no lookup.
            guard !Task.isCancelled else { return }
            let (answer, location) = await findPlace(asked)
            // Withdrawn meanwhile: the answer is nobody's.
            guard !Task.isCancelled else { return }
            update(id) { $0.placeAnswered(answer, at: location) }
        }
        // The task can't start before this: both are on the main actor.
        update(id) { $0.lookup = lookup }
    }
}

/// "Date stamp" under a photo or a video that has been read, then its corner and place.
struct StampControls: View {
    let attachment: Attachment
    let editor: StampEditor
    var soft = Color.secondary
    @Environment(\.dynamicTypeSize) private var typeSize

    private var id: UUID { attachment.id }
    private var stamp: DateStamp { attachment.stamp }
    private var isVideo: Bool { attachment.clip != nil }

    var body: some View {
        if attachment.clip == nil || attachment.clip?.source != nil { controls }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let photo = attachment.photo, !photo.isPrepared {
                Text("Couldn't prepare this photo. Remove it and add it again.").foregroundStyle(.red)
            }
            Toggle(isOn: Binding(get: { stamp.isOn }, set: { editor.setStamp($0, id) })) {
                label("Date stamp", stamp.dateLine ?? (isVideo ? "This video doesn't say when it was filmed" : "This photo doesn't say when it was taken"))
            }
            .disabled(!stamp.isPossible)
            .frame(minHeight: 44)
            .accessibilityIdentifier(isVideo ? "clipStamp" : "photoStamp")
            if stamp.isOn {
                cornerRow
                Toggle(isOn: Binding(get: { stamp.showsPlace }, set: { editor.setPlace($0, id) })) {
                    label("Place", placeLine)
                }
                .disabled(!stamp.canShowPlace)
                .frame(minHeight: 44)
                .accessibilityIdentifier("stampPlace")
            }
        }
        .font(.footnote)
        // In a List, a row with several controls would otherwise fire them together.
        .buttonStyle(.borderless)
    }

    private func label(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle).foregroundStyle(soft).monospacedDigit()
        }
    }

    private var placeLine: String {
        if !stamp.canShowPlace { return isVideo ? "This video has no location" : "This photo has no location" }
        switch stamp.place {
        case .looking: return "Finding the place…"
        case .found(let name): return name
        case .failed(let why): return why
        case .notLookedUp:
            return stamp.usesPhoneLocation ? "Asks for your location when you turn this on" : "Looked up when you turn this on"
        }
    }

    @ViewBuilder private var cornerRow: some View {
        let selection = Binding(get: { stamp.corner }, set: { editor.setCorner($0, id) })
        if typeSize.isAccessibilitySize {
            // As PhotoSizePicker: the segments don't fit, and a Picker's own menu style insets its label.
            Menu {
                Picker("Corner", selection: selection) {
                    ForEach(StampCorner.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
            } label: {
                HStack { Text("Corner: \(stamp.corner.label)"); Image(systemName: "chevron.up.chevron.down") }
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityLabel("Corner")
            .accessibilityValue(stamp.corner.label)
            .accessibilityIdentifier("stampCorner")
        } else {
            HStack {
                Text("Corner")
                Spacer()
                Picker("Corner", selection: selection) {
                    ForEach(StampCorner.allCases, id: \.self) {
                        Image(systemName: $0.symbol).accessibilityLabel($0.label).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 176)
                .accessibilityIdentifier("stampCorner")
            }
            .frame(minHeight: 44)
        }
    }
}
#endif
