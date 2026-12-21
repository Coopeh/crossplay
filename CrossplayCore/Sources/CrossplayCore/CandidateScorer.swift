import Foundation

/// Picks the catalog candidate that is the same recording as a Spotify track.
public enum CandidateScorer {
    /// Spotify and Apple Music disagree on length by this much for the same recording.
    public static let maxDurationDifference = 3.0
    /// A longer difference is accepted when the albums also match, since Apple Music often lists
    /// a single's version of an album track with extra silence or a different edit.
    public static let maxDurationDifferenceWithAlbum = 10.0

    public static func best(for track: SpotifyTrack, among candidates: [CatalogCandidate]) -> CatalogCandidate? {
        let reference = Reference(track)
        var best: (rank: Rank, candidate: CatalogCandidate)?
        for (index, candidate) in candidates.enumerated() {
            guard case .qualifies(let albumMatch, let difference) = reference.evaluate(candidate) else { continue }
            let rank = Rank(albumMismatch: !albumMatch, durationDifference: difference, index: index)
            if best == nil || rank < best!.rank { best = (rank, candidate) }
        }
        return best?.candidate
    }

    /// Why `candidate` is not the same recording as `track`, or nil when it qualifies.
    public static func rejectionReason(of candidate: CatalogCandidate, for track: SpotifyTrack) -> String? {
        if case .rejected(let reason) = Reference(track).evaluate(candidate) { return reason }
        return nil
    }

    private enum Verdict {
        case qualifies(albumMatch: Bool, durationDifference: Double)
        case rejected(String)
    }

    private struct Rank: Comparable {
        let albumMismatch: Bool
        let durationDifference: Double
        let index: Int

        static func < (a: Rank, b: Rank) -> Bool {
            if a.albumMismatch != b.albumMismatch { return !a.albumMismatch }
            if a.durationDifference != b.durationDifference { return a.durationDifference < b.durationDifference }
            return a.index < b.index
        }
    }

    private struct Reference {
        let title: String
        let artist: String
        let album: String
        let durationSeconds: Double

        init(_ track: SpotifyTrack) {
            title = TextNormalizer.title(track.title)
            artist = TextNormalizer.artist(track.artist)
            album = TextNormalizer.album(track.album)
            durationSeconds = track.durationSeconds
        }

        func evaluate(_ candidate: CatalogCandidate) -> Verdict {
            guard TextNormalizer.title(candidate.title) == title else { return .rejected("title differs") }
            guard TextNormalizer.artist(candidate.artist) == artist else { return .rejected("artist differs") }
            let difference = abs(candidate.durationSeconds - durationSeconds)
            let albumMatch = TextNormalizer.album(candidate.album) == album
            if difference <= CandidateScorer.maxDurationDifference {
                return .qualifies(albumMatch: albumMatch, durationDifference: difference)
            }
            if albumMatch, difference <= CandidateScorer.maxDurationDifferenceWithAlbum {
                return .qualifies(albumMatch: true, durationDifference: difference)
            }
            let limit = albumMatch ? CandidateScorer.maxDurationDifferenceWithAlbum : CandidateScorer.maxDurationDifference
            return .rejected("duration differs by \(format(difference)) s (limit \(format(limit)) s, album \(albumMatch ? "matches" : "differs"))")
        }

        private func format(_ value: Double) -> String {
            String(format: "%.1f", value)
        }
    }
}
