import Foundation

/// What to ask Music.app's library for a Spotify track, and which of its answers count as the same
/// recording. The library query is loose (`contains`) so spelling differences still find the song;
/// `best` then applies the catalog path's rules.
public enum LibraryQuery {
    private static let titleCuts = [" (", " [", " - "]
    private static let artistCuts = [", ", " & ", " feat", " x "]
    /// Markers of a different recording that `TextNormalizer.title` drops (it keeps live, acoustic,
    /// remix, edit, demo and instrumental, which already make titles differ).
    private static let markerWords: Set<String> = [
        "live", "acoustic", "remix", "demo", "instrumental", "remaster", "remastered",
    ]

    /// The title before its first ` (`, ` [` or ` - `: "Restoration (feat. BIM)" gives "Restoration".
    public static func title(_ original: String) -> String {
        trimmed(original, cuts: titleCuts)
    }

    /// The primary artist: the text before the first `, `, ` & `, ` feat` or ` x `, ignoring case.
    public static func artist(_ original: String) -> String {
        trimmed(original, cuts: artistCuts)
    }

    /// The candidate that is the same recording as `track`, by the catalog path's scoring, after
    /// rejecting any whose title carries a live, remix, acoustic, demo, instrumental or remaster
    /// marker that the Spotify title lacks, or the other way round.
    public static func best(for track: SpotifyTrack, among candidates: [CatalogCandidate]) -> CatalogCandidate? {
        let wanted = markers(in: track.title)
        let comparable = candidates.filter { markers(in: $0.title) == wanted }
        return CandidateScorer.best(for: track, among: comparable)
    }

    private static func markers(in title: String) -> Set<String> {
        Set(TextNormalizer.plain(title).split(separator: " ").map(String.init)).intersection(markerWords)
    }

    private static func trimmed(_ text: String, cuts: [String]) -> String {
        let cut = cuts.compactMap { text.range(of: $0, options: .caseInsensitive)?.lowerBound }.min()
        let result = cut.map { String(text[..<$0]) } ?? text
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }
}
