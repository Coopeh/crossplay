import Foundation

/// The clean start: Spotify is paused while Music.app starts the song, then released muted.
extension MirrorEngine {
    static let holdTimeoutStatus = MirrorStatus.playingInSpotify(reason: "Apple Music is still adding the song")

    /// What a Spotify snapshot means while Spotify is held.
    enum HoldOutcome {
        /// The hold took care of the snapshot.
        case handled([MirrorAction])
        /// The hold ended; run these actions, then the ordinary rules for the snapshot.
        case ended([MirrorAction])
    }

    /// Pauses Spotify for a start of `id`: Music.app starts at the track's position, or at 0 when it has
    /// only just begun.
    mutating func beginHold(_ id: String, from playback: SpotifyPlayback, at now: Date) -> Double {
        let estimated = playback.estimatedPosition(at: now)
        let position = estimated < Self.cleanStartThreshold ? 0 : estimated
        hold = Hold(position: position, spotifyID: id, startedAt: now, confirmed: false)
        return position
    }

    /// Reads a Spotify snapshot while `hold` is set.
    mutating func resolveHold(at now: Date) -> HoldOutcome {
        guard let held = hold, let playback = spotify else { return .ended([]) }
        // A stopped read is a transient during the pause, so only the hold timeout ends the hold.
        guard playback.state != .stopped, let track = playback.track else { return .handled([]) }
        let sameTrack = track.id == held.spotifyID
        switch playback.state {
        case .paused where sameTrack:
            // Crossplay's own pause; the first one read after the hold began confirms it.
            if !held.confirmed {
                guard playback.capturedAt >= held.startedAt else { return .handled([]) }
                hold?.confirmed = true
            }
            // Where Spotify paused, or was moved to while paused, is where the song starts and Spotify
            // resumes. The hold's own position is an estimate that can predate a seek, which Spotify
            // posts no event for.
            guard abs(playback.positionSeconds - held.position) > Self.seekTolerance else { return .handled([]) }
            hold?.position = playback.positionSeconds
            if case .staging = stage { return .handled([.setMusicPosition(playback.positionSeconds)]) }
            return .handled([])
        case .paused:
            return .handled(reHold(track, at: now))
        case .playing where !playback.outputActive:
            // Connect: a pause that may still be on its way would leave Spotify paused.
            hold = nil
            return .ended(held.confirmed ? [] : [.releaseSpotify(at: held.position)])
        case .playing where sameTrack:
            // Before the pause is confirmed this read can predate it; afterwards it is the user's play.
            guard held.confirmed else { return .handled([]) }
            hold = nil
            // Staging has no start clock under a hold, so the user's play gives it the usual one.
            var actions = restoreIfMuted()
            if case .staging = stage {
                actions.append(.startMusicTimeout(spotifyID: held.spotifyID, seconds: Self.startTimeoutSeconds))
            }
            return .ended(actions)
        default:
            // Playing another track: the ordinary new-track rule starts a hold of its own.
            return .ended([])
        }
    }

    /// Spotify moved to another track while paused by the hold: keep it paused and start that track.
    private mutating func reHold(_ track: SpotifyTrack, at now: Date) -> [MirrorAction] {
        let actions = pauseIfMirroring(at: now)
        hold = Hold(position: 0, spotifyID: track.id, startedAt: now, confirmed: true)
        current = track
        stage = .resolving
        status = .matching
        return actions + [
            .startHoldTimeout(spotifyID: track.id, seconds: Self.maxHoldSeconds),
            .resolve(track),
        ]
    }

    /// Clears the hold and returns the action that lets Spotify play again, if there was a hold.
    mutating func releaseHold() -> [MirrorAction] {
        guard let held = hold else { return [] }
        hold = nil
        return [.releaseSpotify(at: held.position)]
    }

    /// The hold ran out or its song cannot start: let Spotify play it, and stop Music.app in case it
    /// starts late. The resolve goes on in the background, so the match is there next time.
    mutating func giveUpHold(status newStatus: MirrorStatus) -> [MirrorAction] {
        var actions: [MirrorAction] = []
        var late: MusicTrackRef?
        if case .staging(let ref) = stage {
            actions.append(.pauseMusic)
            late = ref
        } else if tail != nil {
            actions.append(.pauseMusic)
        }
        tail = nil
        actions += restoreIfMuted() + releaseHold()
        stage = .failed(lateStart: late)
        status = newStatus
        return actions
    }

    mutating func handleHoldTimeout(_ id: String) -> [MirrorAction] {
        guard hold?.spotifyID == id, current?.id == id else { return [] }
        return giveUpHold(status: Self.holdTimeoutStatus)
    }

    /// Spotify did not pause, so there is nothing to release: carry on as before the clean start.
    mutating func handleHoldFailed(_ id: String) -> [MirrorAction] {
        guard hold?.spotifyID == id else { return [] }
        hold = nil
        // Spotify keeps playing the new track, so Music.app cannot finish the old song.
        var actions: [MirrorAction] = tail == nil ? [] : [.pauseMusic]
        tail = nil
        actions += restoreIfMuted()
        if case .staging = stage {
            actions.append(.startMusicTimeout(spotifyID: id, seconds: Self.startTimeoutSeconds))
        }
        return actions
    }
}
