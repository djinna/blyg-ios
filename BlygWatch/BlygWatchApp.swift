import SwiftUI

@main
struct BlygWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .tint(Color(red: 0x8C / 255, green: 0xC0 / 255, blue: 0xE4 / 255))
        }
    }
}
