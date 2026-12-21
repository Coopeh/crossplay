import Foundation
import os

/// Mutes and restores Spotify's volume so a crash or quit cannot leave it silent: the original volume
/// and a "muted by Crossplay" flag are written to `UserDefaults` before Spotify is muted.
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

    var isMuted: Bool { defaults.bool(forKey: Self.mutedFlagKey) }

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

    /// Sets the saved volume, reads it back, and clears the flag only when the read-back matches.
    /// When Spotify is not running the flag stays set, and the launch rule restores later.
    func restore() async {
        await acquire()
        defer { release() }
        guard isMuted else { return }
        guard let saved = defaults.object(forKey: Self.savedVolumeKey) as? Int else {
            defaults.set(false, forKey: Self.mutedFlagKey)
            return
        }
        do {
            try await spotify.setVolume(saved)
            let readBack = try await spotify.volume()
            if abs(readBack - saved) <= Self.readBackTolerance {
                defaults.set(false, forKey: Self.mutedFlagKey)
            } else {
                Self.logger.error("Spotify volume read back \(readBack), expected \(saved); flag kept")
            }
        } catch ScriptError.notRunning {
            Self.logger.info("Spotify is not running; volume restores when it launches")
        } catch {
            Self.logger.error("volume restore failed: \(String(describing: error), privacy: .public)")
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
