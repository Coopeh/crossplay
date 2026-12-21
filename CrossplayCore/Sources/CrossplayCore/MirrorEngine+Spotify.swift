import Foundation

extension MirrorEngine {
    mutating func handleSpotify(_ playback: SpotifyPlayback, at now: Date) -> [MirrorAction] {
        let previous = spotify
        spotify = playback
        guard active else { return [] }
        return evaluate(previous: previous, at: now)
    }

    /// Reacts to the latest Spotify snapshot (rules 1, 2, 7, 8 and 9).
    mutating func evaluate(previous: SpotifyPlayback?, at now: Date) -> [MirrorAction] {
        guard let playback = spotify, playback.state != .stopped, let track = playback.track else {
            return spotifyStopped(at: now)
        }
        if playback.state == .paused { return spotifyPaused(at: now) }
        guard playback.outputActive else { return spotifyConnect(at: now) }
        if current?.id != track.id { return newTrack(track, at: now) }
        if previous?.state == .paused { return spotifyResumed(at: now) }
        return []
    }

    private mutating func spotifyStopped(at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now)
        resetSession()
        status = .waitingForSpotify
        return actions
    }

    private mutating func spotifyPaused(at now: Date) -> [MirrorAction] {
        if case .mirroring(let mirrored) = stage {
            // Already paused when the user paused from Music.app and Crossplay forwarded it.
            return mirrored.expectedPlaying ? pauseIfMirroring(at: now) : []
        }
        if current == nil { status = .waitingForSpotify }
        return []
    }

    /// Spotify plays to a Connect device: leave it audible and Music.app alone.
    private mutating func spotifyConnect(at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now) + restoreIfMuted()
        resetSession()
        status = .spotifyConnect
        return actions
    }

    private mutating func newTrack(_ track: SpotifyTrack, at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now) + restoreIfMuted() + [.resolve(track)]
        current = track
        stage = .resolving
        status = .matching
        return actions
    }

    private mutating func spotifyResumed(at now: Date) -> [MirrorAction] {
        switch stage {
        case .mirroring(var mirrored):
            // Already playing when the user pressed play in Music.app and Crossplay forwarded it.
            guard !mirrored.expectedPlaying else { return [] }
            mirrored.expectedPlaying = true
            mirrored.pending.append(.init(state: .playing, hex: mirrored.ref.persistentIDHex, at: now))
            stage = .mirroring(mirrored)
            return [.resumeMusic]
        case .ready(let ref):
            guard let current else { return [] }
            return startStaging(ref, trackID: current.id, at: now)
        default:
            return []
        }
    }
}
