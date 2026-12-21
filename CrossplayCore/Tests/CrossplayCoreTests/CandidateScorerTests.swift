import Testing
@testable import CrossplayCore

@Suite("CandidateScorer")
struct CandidateScorerTests {
    let track = SpotifyTrack(
        id: "s1", title: "Weird Fishes/Arpeggi", artist: "Radiohead", album: "In Rainbows",
        durationSeconds: 318)

    func candidate(
        _ id: String, title: String = "Weird Fishes/Arpeggi", artist: String = "Radiohead",
        album: String = "In Rainbows", duration: Double = 318
    ) -> CatalogCandidate {
        CatalogCandidate(catalogID: id, title: title, artist: artist, album: album, durationSeconds: duration)
    }

    @Test("qualifies on equal title and artist within 3 seconds, ignoring decoration")
    func qualifies() {
        let match = candidate("a", title: "Weird Fishes/Arpeggi - 2009 Remaster", duration: 320.5)
        #expect(CandidateScorer.best(for: track, among: [match])?.catalogID == "a")
    }

    @Test("accepts exactly 3 seconds apart on a different album and rejects beyond")
    func durationBoundary() {
        let other = "Some Other Album"
        #expect(CandidateScorer.best(for: track, among: [candidate("a", album: other, duration: 321)])?.catalogID == "a")
        #expect(CandidateScorer.best(for: track, among: [candidate("a", album: other, duration: 321.5)]) == nil)
        #expect(CandidateScorer.best(for: track, among: [candidate("a", album: other, duration: 323)]) == nil)
    }

    @Test("accepts up to 10 seconds apart when the albums match, and rejects beyond")
    func albumDurationBoundary() {
        #expect(CandidateScorer.best(for: track, among: [candidate("a", duration: 328)])?.catalogID == "a")
        #expect(CandidateScorer.best(for: track, among: [candidate("a", duration: 308)])?.catalogID == "a")
        #expect(CandidateScorer.best(for: track, among: [candidate("a", duration: 328.5)]) == nil)
        #expect(CandidateScorer.best(for: track, among: [candidate("a", duration: 300)]) == nil)
    }

    @Test("qualifies a single's listing of an album track: Return To Bass")
    func returnToBass() {
        let spotify = SpotifyTrack(
            id: "s2", title: "Return To Bass", artist: "High Contrast",
            album: "Anti/Thesis: Vol. 3", durationSeconds: 235.5)
        let apple = CatalogCandidate(
            catalogID: "c2", title: "Return To Bass", artist: "High Contrast",
            album: "Anti/Thesis: Vol. 3 - Single", durationSeconds: 240.5)
        #expect(CandidateScorer.best(for: spotify, among: [apple])?.catalogID == "c2")
        #expect(CandidateScorer.rejectionReason(of: apple, for: spotify) == nil)
    }

    @Test("rejects a 5 second difference on a different album")
    func differentAlbumFiveSeconds() {
        let off = candidate("a", album: "Greatest Hits", duration: 323)
        #expect(CandidateScorer.best(for: track, among: [off]) == nil)
    }

    @Test("prefers the matching album over a closer duration on another album")
    func albumBeatsDuration() {
        let close = candidate("close", album: "Greatest Hits", duration: 318.5)
        let sameAlbum = candidate("same", duration: 325)
        #expect(CandidateScorer.best(for: track, among: [close, sameAlbum])?.catalogID == "same")
    }

    @Test("explains each rejection")
    func rejectionReasons() {
        #expect(CandidateScorer.rejectionReason(of: candidate("a", title: "Nude"), for: track) == "title differs")
        #expect(CandidateScorer.rejectionReason(of: candidate("a", artist: "Other"), for: track) == "artist differs")
        #expect(CandidateScorer.rejectionReason(of: candidate("a", album: "X", duration: 323), for: track)
            == "duration differs by 5.0 s (limit 3.0 s, album differs)")
        #expect(CandidateScorer.rejectionReason(of: candidate("a", duration: 340), for: track)
            == "duration differs by 22.0 s (limit 10.0 s, album matches)")
        #expect(CandidateScorer.rejectionReason(of: candidate("a"), for: track) == nil)
    }

    @Test("rejects a different title or primary artist")
    func rejectsMismatch() {
        #expect(CandidateScorer.best(for: track, among: [candidate("a", title: "Nude")]) == nil)
        #expect(CandidateScorer.best(for: track, among: [candidate("a", artist: "Thom Yorke")]) == nil)
    }

    @Test("rejects a live version when Spotify's is the studio one")
    func rejectsLive() {
        #expect(CandidateScorer.best(for: track, among: [candidate("a", title: "Weird Fishes/Arpeggi (Live)")]) == nil)
    }

    @Test("prefers an equal album over a closer duration")
    func albumPreference() {
        let other = candidate("other", album: "Greatest Hits", duration: 318)
        let same = candidate("same", album: "In Rainbows (Deluxe Edition)", duration: 320)
        #expect(CandidateScorer.best(for: track, among: [other, same])?.catalogID == "same")
    }

    @Test("prefers the smallest duration difference among equal albums")
    func durationPreference() {
        let far = candidate("far", duration: 320)
        let near = candidate("near", duration: 318.5)
        #expect(CandidateScorer.best(for: track, among: [far, near])?.catalogID == "near")
    }

    @Test("breaks a full tie by input order")
    func tie() {
        let first = candidate("first")
        let second = candidate("second")
        #expect(CandidateScorer.best(for: track, among: [first, second])?.catalogID == "first")
    }

    @Test("returns nil for no candidates")
    func empty() {
        #expect(CandidateScorer.best(for: track, among: []) == nil)
    }
}
