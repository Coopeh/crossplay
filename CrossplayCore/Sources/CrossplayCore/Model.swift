import Foundation

public enum PlaybackState: String, Sendable, Equatable {
    case playing, paused, stopped
}

public struct SpotifyTrack: Sendable, Equatable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationSeconds: Double

    public init(id: String, title: String, artist: String, album: String, durationSeconds: Double) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
    }
}

public struct SpotifyPlayback: Sendable, Equatable {
    public let state: PlaybackState
    public let track: SpotifyTrack?
    public let positionSeconds: Double
    /// Whether Spotify's own process is producing audio on this Mac (false for a Connect device).
    public let outputActive: Bool
    public let capturedAt: Date

    public init(
        state: PlaybackState, track: SpotifyTrack?, positionSeconds: Double, outputActive: Bool,
        capturedAt: Date
    ) {
        self.state = state
        self.track = track
        self.positionSeconds = positionSeconds
        self.outputActive = outputActive
        self.capturedAt = capturedAt
    }

    /// Where Spotify is at `now`: the captured position plus elapsed time while it plays.
    public func estimatedPosition(at now: Date) -> Double {
        guard state == .playing else { return positionSeconds }
        return positionSeconds + max(0, now.timeIntervalSince(capturedAt))
    }
}

public struct MusicTrackRef: Sendable, Equatable {
    public let persistentIDHex: String
    public let durationSeconds: Double

    public init(persistentIDHex: String, durationSeconds: Double) {
        self.persistentIDHex = persistentIDHex
        self.durationSeconds = durationSeconds
    }
}

public struct CatalogCandidate: Sendable, Equatable {
    public let catalogID: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationSeconds: Double

    public init(catalogID: String, title: String, artist: String, album: String, durationSeconds: Double) {
        self.catalogID = catalogID
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
    }
}
