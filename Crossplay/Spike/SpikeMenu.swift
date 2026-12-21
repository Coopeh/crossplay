import AppKit
import SwiftUI

/// Temporary spike submenu until ED-1158.
struct SpikeMenu: View {
    var body: some View {
        Menu("Spike") {
            Button("Authorize Apple Music") { run { await StagingSpike.shared.authorize() } }
            Button("Stage and play test song") { run { await StagingSpike.shared.stageAndPlay() } }
            Button("Try open location") { run { await StagingSpike.shared.tryOpenLocation() } }
            Button("Probe Spotify audio output") { run { await SpotifyOutputProbe.run() } }
            Button("Reveal log") { revealLog() }
        }
    }

    private func run(_ action: @escaping @Sendable () async -> Void) {
        Task { await action() }
    }

    private func revealLog() {
        let url = SpikeLog.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }
}
