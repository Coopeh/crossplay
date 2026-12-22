import AppKit
import CrossplayCore
import SwiftUI

struct MenuContent: View {
    let coordinator: MirrorCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Toggle("Mirror Spotify to Apple Music", isOn: Binding(
            get: { coordinator.isEnabled },
            set: { coordinator.setEnabled($0) }))
        if let track = coordinator.currentTrack {
            Text("\(track.title) by \(track.artist)")
        }
        if coordinator.isEnabled {
            Text(statusText)
        }
        blockedButtons
        librarySyncWarning
        Divider()
        Button("Settings…") {
            openWindow(id: "settings")
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("Reveal diagnostics log") { revealLog() }
        Button("Quit Crossplay") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Without Sync Library, songs Crossplay adds never reach Music.app, so only library songs can mirror.
    @ViewBuilder
    private var librarySyncWarning: some View {
        switch coordinator.librarySync.problem {
        case .syncLibraryOff:
            Text("Sync Library is off, so new songs can't be added")
            Button("Open Music to turn on Sync Library") {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ScriptRunner.musicBundleID) {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        case .noSubscription:
            Text("Apple Music subscription needed to add songs")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var blockedButtons: some View {
        if case .blocked(let reason) = coordinator.status {
            switch reason {
            case .appleMusicAccess:
                Button("Allow Apple Music access") {
                    Task { await coordinator.requestMusicAuthorization() }
                }
            case .automation, .spotifyLeftPaused:
                Button("Open Automation settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private func revealLog() {
        let url = DiagnosticsLog.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private var statusText: String {
        switch coordinator.status {
        case .off: "Starting"
        case .waitingForSpotify: "Waiting for Spotify"
        case .matching: "Matching song"
        case .addingToLibrary: "Adding to your Apple Music library"
        case .staging: "Preparing in Apple Music"
        case .playingInMusic: "Playing in Apple Music"
        case .unmatched: "Unmatched, playing in Spotify"
        case .playingInSpotify(let reason): "Playing in Spotify: \(reason)"
        case .spotifyConnect: "Spotify Connect"
        case .error(let message): "Error: \(message)"
        case .blocked(.appleMusicAccess): "Apple Music access needed"
        case .blocked(.spotifyLeftPaused): "Spotify was left paused; grant automation and press play"
        case .blocked(.automation(let bundleID)): "Automation access to \(appName(bundleID)) needed. Allow it, then turn the mirror off and on."
        }
    }

    private func appName(_ bundleID: String) -> String {
        bundleID == ScriptRunner.spotifyBundleID ? "Spotify" : "Music"
    }
}
