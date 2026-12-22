import Foundation
import MusicKit

enum LibraryAPIError: Error, CustomStringConvertible {
    case http(status: Int)
    case malformedResponse

    var description: String {
        switch self {
        case .http(let status): "Apple Music API returned HTTP \(status)"
        case .malformedResponse: "Apple Music API response was not in the expected form"
        }
    }
}

/// Library writes through the Apple Music API. MusicKit's `MusicLibrary.add`, `createPlaylist` and
/// `add(_:to:)` are unavailable on macOS, so these call the REST endpoints they wrap through
/// `MusicDataRequest`, which attaches the developer and user tokens. Any non-2xx status throws
/// `LibraryAPIError.http`.
enum AppleMusicLibraryAPI {
    private static let base = "https://api.music.apple.com/v1/me/library"

    /// POST /v1/me/library?ids[songs]=<id>
    static func addSong(id: String) async throws {
        var components = URLComponents(string: base)!
        components.queryItems = [URLQueryItem(name: "ids[songs]", value: id)]
        _ = try await post(components.url!, body: nil)
    }

    /// POST /v1/me/library/playlists. Returns the new library playlist id.
    static func createPlaylist(name: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["attributes": ["name": name]])
        let data = try await post(URL(string: "\(base)/playlists")!, body: body)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let id = (object?["data"] as? [[String: Any]])?.first?["id"] as? String else {
            throw LibraryAPIError.malformedResponse
        }
        return id
    }

    /// POST /v1/me/library/playlists/<id>/tracks
    static func addSong(id songID: String, toPlaylist playlistID: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["data": [["id": songID, "type": "songs"]]])
        _ = try await post(URL(string: "\(base)/playlists/\(playlistID)/tracks")!, body: body)
    }

    /// GET /v1/me/library/playlists, following `next`. Returns the cloud library id (`p.…`) of the first
    /// playlist with this name, or nil. MusicKit's own library ids on macOS are local ones that these
    /// endpoints reject, so the id has to come from here.
    static func findPlaylist(named name: String) async throws -> String? {
        var url = URL(string: "\(base)/playlists?limit=100")!
        while true {
            let data = try await send(url, method: "GET", body: nil)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw LibraryAPIError.malformedResponse
            }
            // Absence is only confirmed by a well-formed page, so a bad body never reads as "no playlist".
            guard let items = object["data"] as? [[String: Any]] else { throw LibraryAPIError.malformedResponse }
            let match = items.first { ($0["attributes"] as? [String: Any])?["name"] as? String == name }
            if let match {
                guard let id = match["id"] as? String else { throw LibraryAPIError.malformedResponse }
                return id
            }
            guard let next = object["next"] else { return nil }
            guard let path = next as? String, let nextURL = URL(string: "https://api.music.apple.com" + path) else {
                throw LibraryAPIError.malformedResponse
            }
            url = nextURL
        }
    }

    private static func post(_ url: URL, body: Data?) async throws -> Data {
        try await send(url, method: "POST", body: body)
    }

    private static func send(_ url: URL, method: String, body: Data?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let response: MusicDataResponse
        do {
            response = try await MusicDataRequest(urlRequest: request).response()
        } catch let error as MusicDataRequest.Error {
            throw LibraryAPIError.http(status: error.status)
        }
        let status = response.urlResponse.statusCode
        guard (200..<300).contains(status) else { throw LibraryAPIError.http(status: status) }
        return response.data
    }
}
