import Testing

@testable import CrossplayCore

struct IsrcPickTests {
    private let track = SpotifyTrack(
        id: "spotify:track:t", title: "Song", artist: "Artist", album: "Original Album", durationSeconds: 200)

    private func candidate(_ id: String, album: String, duration: Double) -> CatalogCandidate {
        CatalogCandidate(catalogID: id, title: "Song", artist: "Artist", album: album, durationSeconds: duration)
    }

    @Test func prefersTheMatchingAlbum() {
        let pick = IsrcPick.best(for: track, among: [
            candidate("compilation", album: "Greatest Hits", duration: 200),
            candidate("original", album: "Original Album (Remastered)", duration: 202),
        ])
        #expect(pick?.catalogID == "original")
    }

    @Test func fallsBackToTheClosestDuration() {
        let pick = IsrcPick.best(for: track, among: [
            candidate("far", album: "X", duration: 206),
            candidate("near", album: "Y", duration: 201),
        ])
        #expect(pick?.catalogID == "near")
    }

    @Test func rejectsADurationBeyondTheAlbumLimit() {
        let pick = IsrcPick.best(for: track, among: [candidate("long", album: "Original Album", duration: 215)])
        #expect(pick == nil)
    }

    @Test func noCandidatesGiveNil() {
        #expect(IsrcPick.best(for: track, among: []) == nil)
    }
}
