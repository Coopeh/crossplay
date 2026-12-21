import Foundation

/// The two identifiers Crossplay reads from MusicKit play parameters, and the conversions between
/// MusicKit's and Music.app's persistent ID encodings.
public struct PlayParameters: Sendable, Equatable {
    public let catalogID: String?
    public let persistentIDHex: String?

    /// Parses play parameters as encoded by `JSONEncoder`. Returns nil when `json` is not a JSON object.
    public init?(json: Data) {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json) else { return nil }
        catalogID = raw.catalogId
        persistentIDHex = raw.persistentID.map(Self.persistentIDHex(fromUnsigned:))
    }

    /// Uppercase 16-digit hex of the ID, the form Music.app's AppleScript `persistent ID` uses.
    public static func persistentIDHex(fromUnsigned value: UInt64) -> String {
        let hex = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }

    /// For Music.app's `playerInfo` `PersistentID`, which may arrive negative.
    public static func persistentIDHex(fromSigned value: Int64) -> String {
        persistentIDHex(fromUnsigned: UInt64(bitPattern: value))
    }

    private struct Raw: Decodable {
        let catalogId: String?
        let persistentID: UInt64?

        enum CodingKeys: String, CodingKey {
            case catalogId
            case persistentID = "musicKit_persistentID"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            catalogId = try container.decodeIfPresent(String.self, forKey: .catalogId)
            persistentID = try Self.decodeID(container)
        }

        private static func decodeID(_ container: KeyedDecodingContainer<CodingKeys>) throws -> UInt64? {
            guard container.contains(.persistentID) else { return nil }
            if let text = try? container.decode(String.self, forKey: .persistentID) {
                return UInt64(text) ?? Int64(text).map { UInt64(bitPattern: $0) }
            }
            if let unsigned = try? container.decode(UInt64.self, forKey: .persistentID) { return unsigned }
            return (try? container.decode(Int64.self, forKey: .persistentID)).map { UInt64(bitPattern: $0) }
        }
    }
}
