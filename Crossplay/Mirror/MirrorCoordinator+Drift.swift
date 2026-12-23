import CrossplayCore
import Foundation

/// Music.app can lose its position while paused, and it posts nothing when it does. A timer reads its
/// position while the mirror follows a playing Spotify, and the engine resyncs it when it is off. A
/// Music.app that has stopped altogether is reported, so the engine can make Spotify audible again.
extension MirrorCoordinator {
    private static let driftInterval = 30.0

    private var driftWanted: Bool { engine.isMirroring && spotifyPlaying }

    /// Runs the periodic check while it is wanted and stops it when it is not. A running timer is left alone.
    func updateDrift() {
        if driftWanted {
            if driftTask == nil { restartDriftTimer(firstCheckAfter: Self.driftInterval) }
        } else {
            driftTask?.cancel()
            driftTask = nil
        }
    }

    /// Replaces the timer: the first check comes after `delay`, then one every `driftInterval`.
    func restartDriftTimer(firstCheckAfter delay: Double) {
        driftTask?.cancel()
        driftTask = Task { [weak self] in
            var wait = delay
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                await self?.checkDrift()
                wait = Self.driftInterval
            }
        }
    }

    private func checkDrift() async {
        guard driftWanted else { return }
        // The read can outlast a track change; a position of the old song says nothing about the new one.
        let trackID = engine.currentTrackID
        let mirroredHex = engine.mirroredPersistentIDHex
        guard let position = (try? await music.position()) ?? nil else {
            if let trackID { scheduleStopCheck(trackID, after: MirrorEngine.stopGraceSeconds) }
            return
        }
        guard engine.currentTrackID == trackID, engine.mirroredPersistentIDHex == mirroredHex
        else { return }
        let actions = process(.musicPosition(position))
        for case .setMusicPosition(let target) in actions {
            DiagnosticsLog.log("drift: Music \(String(format: "%.1f", position)) s, Spotify \(String(format: "%.1f", target)) s")
        }
        enqueue(actions)
    }

    /// Reads Music.app's state after `delay`, so a stop it recovers from by itself is not reported.
    func scheduleStopCheck(_ trackID: String, after delay: Double) {
        stopCheckTask?.cancel()
        stopCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.checkStopped(trackID)
        }
    }

    /// Runs inside `stopCheckTask`, which a `playing` event cancels: a read from before Music.app carried
    /// on would make Spotify audible over it.
    private func checkStopped(_ trackID: String) async {
        guard engine.isMirroring, engine.currentTrackID == trackID, await music.isStopped(),
            !Task.isCancelled
        else { return }
        enqueue(process(.musicStopped(spotifyID: trackID)))
    }
}
