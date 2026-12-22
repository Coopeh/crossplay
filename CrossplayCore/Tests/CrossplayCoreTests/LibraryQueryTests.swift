import Testing
@testable import CrossplayCore

@Suite("LibraryQuery: what to ask the library, and which answers count")
struct LibraryQueryTests {
    @Test("the query is the title before a bracket or dash, and the primary artist", arguments: [
        ("Restoration (feat. BIM)", "High Contrast", "Restoration", "High Contrast"),
        ("Not Dead; Not Born", "Tom Finster", "Not Dead; Not Born", "Tom Finster"),
        ("Read My Mind - Radio Edit", "The Killers", "Read My Mind", "The Killers"),
        ("Song", "A, B & C", "Song", "A"),
        ("Song [Live]", "A & B", "Song", "A"),
        ("Song", "Artist feat. Guest", "Song", "Artist"),
        ("Song", "FKA twigs X Other", "Song", "FKA twigs"),
        ("Hot - Cold", "Artist", "Hot", "Artist"),
    ])
    func derivation(title: String, artist: String, query: String, primary: String) {
        #expect(LibraryQuery.title(title) == query)
        #expect(LibraryQuery.artist(artist) == primary)
    }

    @Test("a title or artist that starts with a cut keeps its text")
    func startsWithCut() {
        #expect(LibraryQuery.title("(Sittin' On) The Dock of the Bay") == "(Sittin' On) The Dock of the Bay")
        #expect(LibraryQuery.title("   ") == "")
        #expect(LibraryQuery.artist(" & Co") == "& Co")
    }

    private let spotify = SpotifyTrack(
        id: "s1", title: "Song", artist: "Artist", album: "Album", durationSeconds: 200)

    private func candidate(
        _ title: String, id: String = "p1", artist: String = "Artist", duration: Double = 200
    ) -> CatalogCandidate {
        CatalogCandidate(catalogID: id, title: title, artist: artist, album: "Album", durationSeconds: duration)
    }

    @Test("the same recording matches, and a feature credit on either side is ignored")
    func sameRecording() {
        #expect(LibraryQuery.best(for: spotify, among: [candidate("Song (feat. X)")])?.catalogID == "p1")
    }

    @Test("a marker only one side has rejects the candidate", arguments: [
        "Song (Live)", "Song (Acoustic)", "Song (Remix)", "Song (Demo)", "Song (Instrumental)",
        "Song - Remastered 2011", "Song (2011 Remaster)",
    ])
    func extraMarker(title: String) {
        #expect(LibraryQuery.best(for: spotify, among: [candidate(title)]) == nil)
    }

    @Test("a marker only the Spotify title has rejects the plain library track", arguments: [
        "Song (Live)", "Song - 2011 Remaster", "Song (Acoustic Version)",
    ])
    func missingMarker(title: String) {
        let track = SpotifyTrack(id: "s2", title: title, artist: "Artist", album: "Album", durationSeconds: 200)
        #expect(LibraryQuery.best(for: track, among: [candidate("Song")]) == nil)
    }

    @Test("a marker both sides share still matches")
    func sharedMarker() {
        let track = SpotifyTrack(id: "s2", title: "Song - Live", artist: "Artist", album: "Album", durationSeconds: 200)
        #expect(LibraryQuery.best(for: track, among: [candidate("Song (Live)")])?.catalogID == "p1")
    }

    @Test("the catalog scorer's artist and duration rules still apply")
    func scorerRules() {
        #expect(LibraryQuery.best(for: spotify, among: [candidate("Song", artist: "Someone Else")]) == nil)
        #expect(LibraryQuery.best(for: spotify, among: [candidate("Song", duration: 230)]) == nil)
    }
}
