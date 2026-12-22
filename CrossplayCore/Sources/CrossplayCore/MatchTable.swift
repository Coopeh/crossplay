import Foundation

/// The matches Crossplay remembers between launches: Spotify track ID to the Music.app track that
/// plays it. Only hits are kept, since the library or catalog may gain a song later.
public struct MatchTable: Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var persistentIDHex: String
        public var durationSeconds: Double
        public var catalogID: String?
        public var lastUsed: Date

        public init(persistentIDHex: String, durationSeconds: Double, catalogID: String?, lastUsed: Date) {
            self.persistentIDHex = persistentIDHex
            self.durationSeconds = durationSeconds
            self.catalogID = catalogID
            self.lastUsed = lastUsed
        }
    }

    public enum FileError: Error, Equatable {
        case unsupportedVersion(Int)
    }

    public static let maxEntries = 5_000
    static let fileVersion = 1

    private struct File: Codable {
        var version: Int
        var matches: [String: Entry]
    }

    public private(set) var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public var count: Int { entries.count }

    public func ref(for spotifyID: String) -> MusicTrackRef? {
        entries[spotifyID].map { MusicTrackRef(persistentIDHex: $0.persistentIDHex, durationSeconds: $0.durationSeconds) }
    }

    /// Stores the match, then drops the entries used longest ago while there are more than `maxEntries`.
    public mutating func record(spotifyID: String, ref: MusicTrackRef, catalogID: String?, at now: Date) {
        entries[spotifyID] = Entry(
            persistentIDHex: ref.persistentIDHex, durationSeconds: ref.durationSeconds,
            catalogID: catalogID, lastUsed: now)
        guard entries.count > Self.maxEntries else { return }
        let oldest = entries.sorted { ($0.value.lastUsed, $0.key) < ($1.value.lastUsed, $1.key) }
            .prefix(entries.count - Self.maxEntries)
        for (key, _) in oldest { entries[key] = nil }
    }

    /// Marks the entry as used now; false when there is none.
    @discardableResult
    public mutating func touch(spotifyID: String, at now: Date) -> Bool {
        guard entries[spotifyID] != nil else { return false }
        entries[spotifyID]?.lastUsed = now
        return true
    }

    public mutating func remove(spotifyID: String) {
        entries[spotifyID] = nil
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(File(version: Self.fileVersion, matches: entries))
    }

    /// Throws when the data is not valid JSON of this shape, or is a version this build does not know.
    public static func decode(_ data: Data) throws -> MatchTable {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: data)
        guard file.version == fileVersion else { throw FileError.unsupportedVersion(file.version) }
        return MatchTable(entries: file.matches)
    }
}
