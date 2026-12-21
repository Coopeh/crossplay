import CrossplayCore
import MusicKit

/// Finds the Apple Music catalog song that is the same recording as a Spotify track.
/// Results are cached by Spotify track ID, misses included; failed searches are not cached.
actor CatalogSearchMatcher {
    private enum Entry {
        case hit(Song)
        case miss
    }

    private static let searchLimit = 10
    private var cache: [String: Entry] = [:]

    private static let rejectionLogLimit = 5

    /// Logs why each of the first few candidates was rejected, to diagnose a miss.
    private func logRejections(_ candidates: [CatalogCandidate], for track: SpotifyTrack) {
        DiagnosticsLog.log("no match for \(track.id): \"\(track.title)\" / \(track.artist) / \"\(track.album)\" / \(track.durationSeconds) s")
        for candidate in candidates.prefix(Self.rejectionLogLimit) {
            let reason = CandidateScorer.rejectionReason(of: candidate, for: track) ?? "qualified"
            DiagnosticsLog.log("  rejected \(candidate.catalogID): \"\(candidate.title)\" / \(candidate.artist) / \"\(candidate.album)\" / \(candidate.durationSeconds) s: \(reason)")
        }
    }

    func match(_ track: SpotifyTrack) async throws -> Song? {
        switch cache[track.id] {
        case .hit(let song):
            DiagnosticsLog.log("match cache hit: \(track.id) -> \(song.id.rawValue)")
            return song
        case .miss:
            DiagnosticsLog.log("match cache hit: \(track.id) -> no match")
            return nil
        case nil: break
        }
        let start = ContinuousClock.now
        var request = MusicCatalogSearchRequest(term: "\(track.title) \(track.artist)", types: [Song.self])
        request.limit = Self.searchLimit
        let songs = try await request.response().songs
        let candidates = songs.compactMap { song in
            song.duration.map {
                CatalogCandidate(
                    catalogID: song.id.rawValue, title: song.title, artist: song.artistName,
                    album: song.albumTitle ?? "", durationSeconds: $0)
            }
        }
        let best = CandidateScorer.best(for: track, among: candidates)
        let song = best.flatMap { best in songs.first { $0.id.rawValue == best.catalogID } }
        cache[track.id] = song.map(Entry.hit) ?? .miss
        DiagnosticsLog.log("match search: \(track.id) \(songs.count) results, \(candidates.count) with duration -> \(song?.id.rawValue ?? "no match") in \(DiagnosticsLog.elapsed(since: start))")
        if song == nil { logRejections(candidates, for: track) }
        return song
    }
}
