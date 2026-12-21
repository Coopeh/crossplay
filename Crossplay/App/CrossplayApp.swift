import SwiftUI

@main
struct CrossplayApp: App {
    var body: some Scene {
        MenuBarExtra("Crossplay", systemImage: "music.note") {
            SpikeMenu()
            Divider()
            Button("Quit Crossplay") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
