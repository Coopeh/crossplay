import Testing

@testable import CrossplayCore

struct PreloadPlanTests {
    private func queued(_ ids: [String]) -> [QueuedTrack] {
        ids.map {
            QueuedTrack(
                spotifyID: $0, isrc: nil,
                track: SpotifyTrack(id: $0, title: $0, artist: "A", album: "B", durationSeconds: 200))
        }
    }

    private func ids(_ tracks: [QueuedTrack]) -> [String] { tracks.map(\.spotifyID) }

    @Test func plansTheFirstThree() {
        let plan = PreloadPlan.next(upcoming: queued(["a", "b", "c", "d"]), currentID: nil, known: [])
        #expect(ids(plan) == ["a", "b", "c"])
    }

    @Test func leavesOutTheCurrentSong() {
        let plan = PreloadPlan.next(upcoming: queued(["cur", "b", "c", "d"]), currentID: "cur", known: [])
        #expect(ids(plan) == ["b", "c"])
    }

    @Test func aKnownSongDoesNotLetThePlanReachAFourth() {
        let plan = PreloadPlan.next(upcoming: queued(["a", "b", "c", "d"]), currentID: nil, known: ["b"])
        #expect(ids(plan) == ["a", "c"])
    }

    @Test func duplicatesCountOnceButUsePositions() {
        let plan = PreloadPlan.next(upcoming: queued(["a", "a", "b", "c"]), currentID: nil, known: [])
        #expect(ids(plan) == ["a", "b"])
    }

    @Test func theWindowIsTheUnfilteredFirstThreePlusTheCurrentSong() {
        let window = PreloadPlan.window(upcoming: queued(["a", "b", "c", "d"]), currentID: "cur")
        #expect(window == ["a", "b", "c", "cur"])
    }
}
