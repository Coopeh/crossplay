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
        guard playback.outputActive else { return spotifyConnect(track, at: now) }
        if current?.id != track.id { return newTrack(track, at: now) }
        // Back on the Mac with a match waiting (after Connect, or a match that arrived while paused).
        if case .ready(let ref) = stage {
            return restoreIfMuted() + startStaging(ref, trackID: track.id, at: now)
        }
        if previous?.state == .paused { return spotifyResumed(at: now) }
        return spotifySeek(from: previous, at: now)
    }

    /// Spotify posts no notification for a jump within a track, so consecutive snapshots reveal it.
    private mutating func spotifySeek(from previous: SpotifyPlayback?, at now: Date) -> [MirrorAction] {
        guard let playback = spotify, let previous, previous.state == .playing,
            previous.track?.id == playback.track?.id,
            abs(playback.positionSeconds - previous.estimatedPosition(at: playback.capturedAt)) > Self.seekTolerance,
            case .mirroring(let mirrored) = stage
        else { return [] }
        if mirrored.expectedPlaying { return [.setMusicPosition(playback.estimatedPosition(at: now))] }
        // Music's version ended or moved on while Spotify restarted the same track (repeat-one).
        guard let current else { return [] }
        return startStaging(mirrored.ref, trackID: current.id, at: now)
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

    /// Spotify plays to a Connect device: leave it audible and Music.app silent, but keep following the
    /// track and matching it, so the return to the Mac starts from a ready match.
    private mutating func spotifyConnect(_ track: SpotifyTrack, at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now) + restoreIfMuted()
        if current?.id != track.id {
            current = track
            stage = .resolving
            status = .spotifyConnect
            return actions + [.resolve(track)]
        }
        switch stage {
        case .mirroring(let mirrored):
            stage = .ready(mirrored.ref)
        case .staging(let ref):
            stage = .ready(ref)
        case .failed(lateStart: .some):
            stage = .failed(lateStart: nil)
        default:
            break
        }
        // A failed match keeps showing why it failed.
        if case .failed = stage {} else { status = .spotifyConnect }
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
            // Compare with where Music stopped, not with the last snapshot: a seek made while paused is
            // already in the paused snapshots. A small move is left alone so resuming stays inaudible.
            let pausedAt = mirrored.pausedAt
            mirrored.pausedAt = nil
            stage = .mirroring(mirrored)
            guard let position = spotify?.estimatedPosition(at: now), let pausedAt,
                abs(position - pausedAt) > Self.seekTolerance
            else { return [.resumeMusic] }
            return [.resumeMusic, .setMusicPosition(position)]
        default:
            return []
        }
    }
}
