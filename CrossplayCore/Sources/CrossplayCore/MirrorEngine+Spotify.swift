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
        var leading: [MirrorAction] = []
        if hold != nil {
            switch resolveHold(at: now) {
            case .handled(let actions): return actions
            case .ended(let actions):
                // The hold ended while Music.app was finishing the old song: stop it.
                leading = tail == nil ? actions : [.pauseMusic] + actions
                tail = nil
            }
        }
        return leading + evaluateUnheld(previous: previous, at: now)
    }

    private mutating func evaluateUnheld(previous: SpotifyPlayback?, at now: Date) -> [MirrorAction] {
        guard let playback = spotify, playback.state != .stopped, let track = playback.track else {
            return spotifyStopped(at: now)
        }
        if playback.state == .paused { return spotifyPaused(at: now) }
        guard playback.outputActive else { return spotifyConnect(track, at: now) }
        if current?.id != track.id { return newTrack(track, from: playback, previous: previous, at: now) }
        // Back on the Mac with a match waiting (after Connect, or a match that arrived while paused).
        if case .ready(let ref) = stage {
            let position = beginHold(track.id, from: playback, at: now)
            // The timer starts before the play request, which can wait on a slow Music.app.
            return [.holdSpotify, .startHoldTimeout(spotifyID: track.id, seconds: Self.maxHoldSeconds)]
                + startStaging(ref, trackID: track.id, from: position, withTimeout: false)
        }
        endReleaseWindow()
        if previous?.state == .paused { return spotifyResumed(at: now) }
        return spotifySeek(from: previous, at: now)
    }

    /// The first `playing` snapshot after a release ends the window in which a `paused` one is stale.
    private mutating func endReleaseWindow() {
        guard case .mirroring(var mirrored) = stage, mirrored.releasingUntil != nil else { return }
        mirrored.releasingUntil = nil
        stage = .mirroring(mirrored)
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
        return startStaging(
            mirrored.ref, trackID: current.id, from: playback.estimatedPosition(at: now), withTimeout: true)
    }

    private mutating func spotifyStopped(at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now)
        resetSession()
        status = .waitingForSpotify
        return actions
    }

    private mutating func spotifyPaused(at now: Date) -> [MirrorAction] {
        if case .mirroring(let mirrored) = stage {
            // A stale read from just before Crossplay released Spotify.
            if let until = mirrored.releasingUntil, now < until { return [] }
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

    /// Spotify plays a new track on this Mac: pause it and start the song in Music.app first. A muted
    /// Spotify stays muted while paused, so the volume is not restored here. At a natural end Music.app
    /// is left to finish the old song first (the tail).
    private mutating func newTrack(
        _ track: SpotifyTrack, from playback: SpotifyPlayback, previous: SpotifyPlayback?, at now: Date
    ) -> [MirrorAction] {
        if let hex = naturalEndHex(previous: previous, playback: playback) {
            return startTail(track, after: hex, from: playback, at: now)
        }
        let paused = pauseIfMirroring(at: now)
        _ = beginHold(track.id, from: playback, at: now)
        current = track
        stage = .resolving
        status = .matching
        return paused + [
            .holdSpotify,
            .startHoldTimeout(spotifyID: track.id, seconds: Self.maxHoldSeconds),
            .resolve(track),
        ]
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
