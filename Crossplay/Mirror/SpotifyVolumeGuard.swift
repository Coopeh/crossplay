import CrossplayCore
import Foundation
import os

/// Mutes and restores Spotify's volume so a crash or quit cannot leave it silent: the original volume
/// and a "muted by Crossplay" flag are written to `UserDefaults` before Spotify is muted. A saved
/// volume of 0 restores to full volume, so Spotify is never restored to silence.
///
/// An actor is reentrant at every `await`, so `mute` and `restore` each run as one serialised
/// operation: a second call waits until the first has finished, and they never interleave.
actor SpotifyVolumeGuard {
    static let mutedFlagKey = "spotifyMutedByCrossplay"
    static let savedVolumeKey = "spotifyVolumeBeforeMute"
    /// Spotify rounds its volume, so a read-back one off from the value set still counts as restored.
    private static let readBackTolerance = 1
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "volume")

    private let spotify: SpotifyClient
    private let defaults = UserDefaults.standard
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(spotify: SpotifyClient) {
        self.spotify = spotify
    }

    /// Readable without awaiting: `UserDefaults` is thread-safe.
    nonisolated var isMuted: Bool { UserDefaults.standard.bool(forKey: Self.mutedFlagKey) }

    /// Saves the volume, zero included, only when the flag is clear, so a second mute never overwrites
    /// the user's real volume with 0 and a stale saved volume is never restored. Sets the flag, then mutes.
    func mute() async throws {
        await acquire()
        defer { release() }
        let volume = try await spotify.volume()
        if !isMuted { defaults.set(volume, forKey: Self.savedVolumeKey) }
        defaults.set(true, forKey: Self.mutedFlagKey)
        try await spotify.setVolume(0)
    }

    enum RestoreResult: Sendable {
        case restored, notNeeded
        /// The flag is still set: the caller must try again at the next restore point.
        case deferred
    }

    /// Sets the saved volume (full volume when it was 0), reads it back, and clears the flag only when the read-back matches.
    /// While Spotify plays to another device the volume belongs to that device, so nothing is set and
    /// the restore is deferred. When Spotify is not running the flag stays set, and the launch rule
    /// restores later.
    func restore() async -> RestoreResult {
        await acquire()
        defer { release() }
        guard isMuted else { return .notNeeded }
        guard let savedVolume = defaults.object(forKey: Self.savedVolumeKey) as? Int else {
            defaults.set(false, forKey: Self.mutedFlagKey)
            return .restored
        }
        if let current = try? await spotify.snapshot(), current.state == .playing, !current.outputActive {
            DiagnosticsLog.log("volume restore deferred: Spotify plays to another device")
            return .deferred
        }
        let saved = SpotifyVolume.restoreTarget(saved: savedVolume)
        if saved != savedVolume { DiagnosticsLog.log("volume restore: saved volume \(savedVolume), restoring \(saved)") }
        do {
            try await spotify.setVolume(saved)
            let readBack = try await spotify.volume()
            guard abs(readBack - saved) <= Self.readBackTolerance else {
                Self.logger.error("Spotify volume read back \(readBack), expected \(saved); flag kept")
                return .deferred
            }
            defaults.set(false, forKey: Self.mutedFlagKey)
            return .restored
        } catch ScriptError.notRunning {
            Self.logger.info("Spotify is not running; volume restores when it launches")
            return .deferred
        } catch {
            Self.logger.error("volume restore failed: \(String(describing: error), privacy: .public)")
            return .deferred
        }
    }

    // MARK: Serialisation

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    /// Hands the lock to the next waiter, which keeps `busy` set.
    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
