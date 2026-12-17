import CoreLocation
import SwiftUI

// The Watch app compiles Shared/Posting too, and posts no photos.
#if os(iOS)

/// Changes one photo's stamp in a list that may have changed by the time a place name arrives,
/// and remembers the corner and switch the person chose.
struct StampEditor {
    /// Runs the change on the photo with this id, if it's still there.
    let update: (UUID, (inout PickedPhoto) -> Void) -> Void
    /// Answers for a photo whose Place was just turned on.
    var findPlace: (PickedPhoto) async -> (PickedPhoto.Place, CLLocation?) = StampEditor.photoPlace

    static func photoPlace(_ photo: PickedPhoto) async -> (PickedPhoto.Place, CLLocation?) {
        guard let coordinate = photo.metadata.coordinate else { return (.failed(PlaceLookup.noName), nil) }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let name = await PlaceLookup.name(for: location) else { return (.failed(PlaceLookup.noName), nil) }
        return (.found(name), location)
    }

    func setStamp(_ on: Bool, _ id: UUID) {
        update(id) { $0.setStamp(on) }
        PhotoStamp.remembered.isOn = on
    }

    func setCorner(_ corner: StampCorner, _ id: UUID) {
        update(id) { $0.setCorner(corner) }
        PhotoStamp.remembered.corner = corner
    }

    func setPlace(_ on: Bool, _ id: UUID) {
        var asked: PickedPhoto?
        update(id) { if $0.setPlace(on) { asked = $0 } }
        guard let asked else { return }
        let lookup = Task {
            // Withdrawn before it started: no location fix, no lookup.
            guard !Task.isCancelled else { return }
            let (answer, location) = await findPlace(asked)
            // Withdrawn meanwhile: the answer is nobody's.
            guard !Task.isCancelled else { return }
            update(id) {
                $0.taken?.location = location
                $0.placeAnswered(answer)
            }
        }
        // The task can't start before this: both are on the main actor.
        update(id) { $0.lookup = lookup }
    }
}

/// "Date stamp" under a photo, then its corner and place.
struct StampControls: View {
    let photo: PickedPhoto
    let editor: StampEditor
    var soft = Color.secondary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !photo.isPrepared {
                Text("Couldn't prepare this photo. Remove it and add it again.").foregroundStyle(.red)
            }
            Toggle(isOn: Binding(get: { photo.stamp.isOn }, set: { editor.setStamp($0, photo.id) })) {
                label("Date stamp", photo.dateLine ?? "This photo doesn't say when it was taken")
            }
            .disabled(!photo.canStamp)
            .frame(minHeight: 44)
            .accessibilityIdentifier("photoStamp")
            if photo.stamp.isOn {
                cornerRow
                Toggle(isOn: Binding(get: { photo.stamp.showsPlace }, set: { editor.setPlace($0, photo.id) })) {
                    label("Place", placeLine)
                }
                .disabled(!photo.canShowPlace)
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
        if !photo.canShowPlace { return "This photo has no location" }
        switch photo.place {
        case .looking: return "Finding the place…"
        case .found(let name): return name
        case .failed(let why): return why
        case .notLookedUp:
            return photo.taken == nil ? "Looked up when you turn this on" : "Asks for your location when you turn this on"
        }
    }

    @ViewBuilder private var cornerRow: some View {
        let selection = Binding(get: { photo.stamp.corner }, set: { editor.setCorner($0, photo.id) })
        if typeSize.isAccessibilitySize {
            // As PhotoSizePicker: the segments don't fit, and a Picker's own menu style insets its label.
            Menu {
                Picker("Corner", selection: selection) {
                    ForEach(StampCorner.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
            } label: {
                HStack { Text("Corner: \(photo.stamp.corner.label)"); Image(systemName: "chevron.up.chevron.down") }
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityLabel("Corner")
            .accessibilityValue(photo.stamp.corner.label)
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
