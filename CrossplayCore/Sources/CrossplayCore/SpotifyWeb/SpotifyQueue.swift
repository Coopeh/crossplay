import Foundation

/// A track from the queue, with the id Spotify's AppleScript reports for it.
public struct QueuedTrack: Sendable, Equatable {
    /// `spotify:track:<id>`, the same id `SpotifyClient` reads.
    public let spotifyID: String
    public let isrc: String?
    public let track: SpotifyTrack

    public init(spotifyID: String, isrc: String?, track: SpotifyTrack) {
        self.spotifyID = spotifyID
        self.isrc = isrc
        self.track = track
    }
}

public struct SpotifyQueue: Sendable, Equatable {
    public let current: QueuedTrack?
    public let upcoming: [QueuedTrack]

    public init(current: QueuedTrack?, upcoming: [QueuedTrack]) {
        self.current = current
        self.upcoming = upcoming
    }

    public static let empty = SpotifyQueue(current: nil, upcoming: [])

    private struct Response: Decodable {
        let currently_playing: Item?
        let queue: [Item]?
    }

    private struct Item: Decodable {
        struct Artist: Decodable { let name: String? }
        struct Album: Decodable { let name: String? }
        struct ExternalIDs: Decodable { let isrc: String? }

        let type: String?
        let uri: String?
        let name: String?
        let artists: [Artist]?
        let album: Album?
        let duration_ms: Double?
        let is_local: Bool?
        let external_ids: ExternalIDs?
    }

    /// Episodes, local files and items without a uri or duration are left out. The artist is the first
    /// one listed, which is the one Spotify's AppleScript reports.
    public static func decode(_ data: Data) throws -> SpotifyQueue {
        let response = try JSONDecoder().decode(Response.self, from: data)
        return SpotifyQueue(
            current: response.currently_playing.flatMap(queuedTrack),
            upcoming: (response.queue ?? []).compactMap(queuedTrack))
    }

    /// The ISRC in a single `GET /v1/tracks/{id}` response, which is one such item.
    public static func decodeISRC(_ data: Data) throws -> String? {
        queuedTrack(try JSONDecoder().decode(Item.self, from: data))?.isrc
    }

    private static func queuedTrack(_ item: Item) -> QueuedTrack? {
        guard item.type == "track", item.is_local != true, let uri = item.uri, let duration = item.duration_ms
        else { return nil }
        let isrc = item.external_ids?.isrc.flatMap { $0.isEmpty ? nil : $0 }
        let track = SpotifyTrack(
            id: uri, title: item.name ?? "", artist: item.artists?.first?.name ?? "",
            album: item.album?.name ?? "", durationSeconds: duration / 1000)
        return QueuedTrack(spotifyID: uri, isrc: isrc, track: track)
    }
}
