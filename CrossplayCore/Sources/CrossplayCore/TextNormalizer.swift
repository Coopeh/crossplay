import Foundation

/// Normalises song metadata so Spotify's and Apple Music's spellings of one recording compare equal,
/// while keeping markers that make a different recording (live, acoustic, remix, edit, demo, instrumental).
public enum TextNormalizer {
    private static let droppableWords: Set<String> = [
        "remaster", "remastered", "mono", "stereo", "deluxe", "anniversary",
    ]
    private static let droppablePhrases = ["bonus track", "single version", "album version"]
    private static let recordingWords: Set<String> = [
        "live", "acoustic", "remix", "edit", "demo", "instrumental",
    ]
    private static let featureWords: Set<String> = ["feat", "ft", "featuring"]
    private static let albumDecorationWords: Set<String> = ["expanded", "bonus"]
    private static let albumDecorationPhrases = ["single", "ep"]
    private static let artistSeparators = [", ", " & ", " x ", " feat"]

    /// Lowercase, fold diacritics and width, `&` to `and`, strip punctuation, collapse whitespace.
    public static func plain(_ text: String) -> String {
        let folded = text
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")
        let kept = folded.filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
        return kept.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `plain` plus: drop remaster, mono, stereo, deluxe, anniversary, bonus track, single or album
    /// version and lone-year suffixes or bracket groups, and feature credits.
    public static func title(_ text: String) -> String {
        clean(text, isDecoration: isDroppableDecoration, dropsFeatures: true)
    }

    /// `title` rules without feature credits, plus a trailing `- Single`, `- EP`, `(Single)` or `(EP)`
    /// and bracketed or dashed deluxe, expanded, remastered, anniversary or bonus edition suffixes.
    public static func album(_ text: String) -> String {
        clean(text, isDecoration: isAlbumDecoration, dropsFeatures: false)
    }

    private static func clean(
        _ text: String, isDecoration: (String) -> Bool, dropsFeatures: Bool
    ) -> String {
        var working = text
        while let dash = working.range(of: " - ", options: .backwards),
            isDecoration(String(working[dash.upperBound...]))
        {
            working = String(working[..<dash.lowerBound])
        }
        let stripped = plain(withoutDroppableGroups(working, isDecoration: isDecoration, dropsFeatures: dropsFeatures))
        let result = dropsFeatures ? withoutFeatureCredit(stripped) : stripped
        return result.isEmpty ? plain(text) : result
    }

    private static func isAlbumDecoration(_ text: String) -> Bool {
        if isDroppableDecoration(text) { return true }
        let words = plain(text).split(separator: " ").map(String.init)
        guard !words.isEmpty, recordingWords.isDisjoint(with: words) else { return false }
        return albumDecorationPhrases.contains(words.joined(separator: " "))
            || !albumDecorationWords.isDisjoint(with: words)
    }

    /// `plain` of the primary artist: the text before the first `, `, ` & `, ` x ` or ` feat`.
    public static func artist(_ text: String) -> String {
        let cut = artistSeparators
            .compactMap { text.range(of: $0, options: .caseInsensitive)?.lowerBound }
            .min()
        let primary = cut.map { String(text[..<$0]) } ?? text
        let result = plain(primary)
        return result.isEmpty ? plain(text) : result
    }

    private static func isDroppableDecoration(_ text: String) -> Bool {
        let normalised = plain(text)
        let words = normalised.split(separator: " ").map(String.init)
        guard !words.isEmpty, recordingWords.isDisjoint(with: words) else { return false }
        if words.count == 1, normalised.count == 4, normalised.allSatisfy(\.isNumber) { return true }
        if !droppableWords.isDisjoint(with: words) { return true }
        let padded = " \(normalised) "
        return droppablePhrases.contains { padded.contains(" \($0) ") }
    }

    private static func isFeatureCredit(_ text: String) -> Bool {
        guard let first = plain(text).split(separator: " ").first else { return false }
        return featureWords.contains(String(first))
    }

    private static func withoutDroppableGroups(
        _ text: String, isDecoration: (String) -> Bool, dropsFeatures: Bool
    ) -> String {
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "(" || character == "[",
                let close = text[index...].firstIndex(where: { $0 == ")" || $0 == "]" })
            {
                let inner = String(text[text.index(after: index)..<close])
                let next = text.index(after: close)
                if !isDecoration(inner) && !(dropsFeatures && isFeatureCredit(inner)) {
                    output += text[index..<next]
                }
                index = next
                continue
            }
            output.append(character)
            index = text.index(after: index)
        }
        return output
    }

    /// Cuts an unbracketed `feat. X` credit and everything after it.
    private static func withoutFeatureCredit(_ normalised: String) -> String {
        let words = normalised.split(separator: " ").map(String.init)
        guard let cut = words.indices.dropFirst().first(where: { featureWords.contains(words[$0]) }) else {
            return normalised
        }
        return words[..<cut].joined(separator: " ")
    }
}
