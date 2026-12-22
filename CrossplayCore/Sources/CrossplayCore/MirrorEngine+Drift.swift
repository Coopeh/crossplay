import Foundation

/// Music.app can lose its position while paused or after a resume, and nothing else notices: the caller
/// reads its position now and then, and the engine moves it back when it is off Spotify's.
extension MirrorEngine {
    mutating func checkDrift(musicPosition: Double, at now: Date) -> [MirrorAction] {
        guard case .mirroring(let mirrored) = stage, mirrored.expectedPlaying, hold == nil,
            let spotify, spotify.state == .playing, spotify.outputActive,
            !mirrored.pending.contains(where: { now.timeIntervalSince($0.at) <= Self.echoWindow })
        else { return [] }
        let expected = spotify.estimatedPosition(at: now)
        guard abs(musicPosition - expected) > Self.seekTolerance else { return [] }
        return [.setMusicPosition(expected)]
    }
}
