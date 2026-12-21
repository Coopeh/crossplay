import AppKit
import SwiftUI

@main
struct CrossplayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(coordinator: delegate.coordinator)
        } label: {
            Image(systemName: delegate.coordinator.status == .playingInMusic ? "music.note.list" : "music.note")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let shutdownBound = Duration.seconds(2)
    let coordinator = MirrorCoordinator()
    private var replied = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator.start()
    }

    /// Turns the mirror off first, so Spotify's volume is restored and Music is paused, but never
    /// holds the quit for longer than the bound.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await coordinator.shutdown()
            reply(sender)
        }
        Task {
            try? await Task.sleep(for: Self.shutdownBound)
            reply(sender)
        }
        return .terminateLater
    }

    private func reply(_ application: NSApplication) {
        guard !replied else { return }
        replied = true
        application.reply(toApplicationShouldTerminate: true)
    }
}
