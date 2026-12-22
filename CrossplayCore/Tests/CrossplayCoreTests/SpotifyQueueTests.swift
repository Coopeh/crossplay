import Foundation
import Testing

@testable import CrossplayCore

struct SpotifyQueueTests {
    static func item(
        id: String, name: String = "Song", artist: String = "Artist", album: String = "Album",
        durationMs: Int = 200_000, isrc: String? = "USABC1234567", type: String = "track", local: Bool = false
    ) -> String {
        let external = isrc.map { "{\"isrc\":\"\($0)\"}" } ?? "{}"
        return """
            {"type":"\(type)","uri":"spotify:\(type):\(id)","name":"\(name)",
             "artists":[{"name":"\(artist)"},{"name":"Second"}],"album":{"name":"\(album)"},
             "duration_ms":\(durationMs),"is_local":\(local),"external_ids":\(external)}
            """
    }

    @Test func decodesTheCurrentTrackAndTheUpcomingOnes() throws {
        let json = """
            {"currently_playing":\(Self.item(id: "cur", name: "Now", artist: "A", album: "Alb", durationMs: 215_500)),
             "queue":[\(Self.item(id: "n1")),\(Self.item(id: "n2", name: "Two"))]}
            """
        let queue = try SpotifyQueue.decode(Data(json.utf8))
        #expect(queue.current?.spotifyID == "spotify:track:cur")
        #expect(queue.current?.isrc == "USABC1234567")
        #expect(queue.current?.track == SpotifyTrack(
            id: "spotify:track:cur", title: "Now", artist: "A", album: "Alb", durationSeconds: 215.5))
        #expect(queue.upcoming.map(\.spotifyID) == ["spotify:track:n1", "spotify:track:n2"])
    }

    @Test func skipsEpisodesAndLocalTracks() throws {
        let json = """
            {"currently_playing":null,
             "queue":[\(Self.item(id: "ep", type: "episode")),\(Self.item(id: "loc", local: true)),\(Self.item(id: "ok"))]}
            """
        let queue = try SpotifyQueue.decode(Data(json.utf8))
        #expect(queue.current == nil)
        #expect(queue.upcoming.map(\.spotifyID) == ["spotify:track:ok"])
    }

    @Test func aMissingIsrcGivesNil() throws {
        let json = "{\"currently_playing\":\(Self.item(id: "x", isrc: nil)),\"queue\":[]}"
        #expect(try SpotifyQueue.decode(Data(json.utf8)).current?.isrc == nil)
    }

    @Test func skipsItemsWithoutAUriOrDuration() throws {
        let json = """
            {"currently_playing":null,"queue":[{"type":"track","name":"No uri","duration_ms":1000},
            {"type":"track","uri":"spotify:track:nodur","name":"No duration"}]}
            """
        #expect(try SpotifyQueue.decode(Data(json.utf8)).upcoming.isEmpty)
    }

    @Test func notJSONThrows() {
        #expect(throws: (any Error).self) { try SpotifyQueue.decode(Data("nope".utf8)) }
    }
}
