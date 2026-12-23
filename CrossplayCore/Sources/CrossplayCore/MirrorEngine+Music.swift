import Foundation

extension MirrorEngine {
    /// Reacts to Music.app's player state (rules 4, 11, 12 and 13).
    mutating func handleMusic(
        _ state: PlaybackState, _ hex: String?, _ spotifyPosition: Double?, _ direction: SkipDirection,
        at now: Date
    ) -> [MirrorAction] {
        if let tail { return musicDuringTail(tail, state, hex) }
        switch stage {
        case .staging(let ref):
            guard state == .playing, hex == ref.persistentIDHex else { return [] }
            return musicStarted(ref, spotifyPosition: spotifyPosition, at: now)
        case .mirroring(var mirrored):
            let actions = mirroredMusicEvent(
                state, hex, spotifyPosition, direction, &mirrored, at: now)
            stage = .mirroring(mirrored)
            return actions
        case .failed(lateStart: let late?):
            // Music.app started the song after Spotify took it over (a timed-out start or a mid-song stop): stop it once.
            guard state == .playing, hex == late.persistentIDHex else { return [] }
            stage = .failed(lateStart: nil)
            return [.pauseMusic]
        default:
            return []
        }
    }

    private mutating func musicStarted(
        _ ref: MusicTrackRef, spotifyPosition: Double?, at now: Date
    ) -> [MirrorAction] {
        if let held = hold { return musicStartedUnderHold(ref, held: held, at: now) }
        let spotifyPlaying = spotify?.state == .playing
        let position = spotifyPosition ?? spotify?.estimatedPosition(at: now) ?? 0
        var mirrored = Mirrored(ref: ref, expectedPlaying: spotifyPlaying)
        var actions: [MirrorAction] = [.setMusicPosition(position), .muteSpotify]
        if !spotifyPlaying {
            mirrored.pausedAt = position
            mirrored.pending.append(.init(state: .paused, hex: ref.persistentIDHex, at: now))
            actions.append(.pauseMusic)
        }
        stage = .mirroring(mirrored)
        spotifyMuted = true
        status = .playingInMusic
        return actions
    }

    /// Music.app started the song at the held position, so Spotify is muted and released to play along.
    private mutating func musicStartedUnderHold(
        _ ref: MusicTrackRef, held: Hold, at now: Date
    ) -> [MirrorAction] {
        var mirrored = Mirrored(ref: ref, expectedPlaying: true)
        mirrored.releasingUntil = now.addingTimeInterval(Self.echoWindow)
        stage = .mirroring(mirrored)
        hold = nil
        spotifyMuted = true
        status = .playingInMusic
        return [.muteSpotify, .releaseSpotify(at: held.position)]
    }

    private func mirroredMusicEvent(
        _ state: PlaybackState, _ hex: String?, _ spotifyPosition: Double?, _ direction: SkipDirection,
        _ mirrored: inout Mirrored, at now: Date
    ) -> [MirrorAction] {
        // Rule 11: Music.app echoes what Crossplay asked for, late and possibly out of order.
        mirrored.pending.removeAll { now.timeIntervalSince($0.at) > Self.echoWindow }
        if !mirrored.pending.isEmpty {
            if let match = mirrored.pending.firstIndex(where: { $0.state == state && $0.hex == hex }) {
                mirrored.pending.remove(at: match)
            }
            return []
        }

        let isMirroredTrack = hex == mirrored.ref.persistentIDHex
        let ended = spotifyPosition.map { $0 >= mirrored.ref.durationSeconds - Self.endTolerance }

        switch (state, isMirroredTrack) {
        case (.playing, true):
            guard !mirrored.expectedPlaying else { return [] }
            mirrored.expectedPlaying = true
            return [.forwardToSpotify(.play)]
        case (.playing, false):
            // Rule 13. Crossplay pauses the other track either way.
            mirrored.expectedPlaying = false
            mirrored.pending.append(.init(state: .paused, hex: hex, at: now))
            // A missing position or one near the end means the Music version ended and Spotify moves on itself.
            guard ended == false else { return [.pauseMusic] }
            switch direction {
            case .forward: return [.pauseMusic, .forwardToSpotify(.next)]
            case .backward: return [.pauseMusic, .forwardToSpotify(.previous)]
            case .unknown: return [.pauseMusic]
            }
        case (_, true):
            guard mirrored.expectedPlaying, let ended else { return [] }
            mirrored.expectedPlaying = false
            mirrored.pausedAt = spotifyPosition ?? spotify?.estimatedPosition(at: now)
            // Natural end: Spotify moves on itself (or repeats), so nothing is forwarded.
            return ended ? [] : [.forwardToSpotify(.pause)]
        case (_, false):
            guard state == .stopped, hex == nil, mirrored.expectedPlaying, let current else { return [] }
            guard ended != true else {
                // Music ran out of tracks at the natural end: it is no longer playing the mirrored track.
                mirrored.expectedPlaying = false
                return []
            }
            return [.checkMusicStopped(spotifyID: current.id, afterSeconds: Self.stopGraceSeconds)]
        }
    }
}
