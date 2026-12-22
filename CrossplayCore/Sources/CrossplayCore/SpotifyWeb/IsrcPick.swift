/// Chooses among catalog songs that all carry the track's ISRC.
public enum IsrcPick {
    /// An album-title match first, then the smallest length difference. A candidate whose length differs
    /// by more than `CandidateScorer.maxDurationDifferenceWithAlbum` is not the recording.
    public static func best(for track: SpotifyTrack, among candidates: [CatalogCandidate]) -> CatalogCandidate? {
        let album = TextNormalizer.album(track.album)
        var best: (albumMismatch: Int, difference: Double, candidate: CatalogCandidate)?
        for candidate in candidates {
            let difference = abs(candidate.durationSeconds - track.durationSeconds)
            guard difference <= CandidateScorer.maxDurationDifferenceWithAlbum else { continue }
            let mismatch = TextNormalizer.album(candidate.album) == album ? 0 : 1
            if let held = best, (mismatch, difference) >= (held.albumMismatch, held.difference) { continue }
            best = (mismatch, difference, candidate)
        }
        return best?.candidate
    }
}
