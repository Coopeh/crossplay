import Foundation
import MusicKit

enum LibraryAPIError: Error, CustomStringConvertible {
    case http(status: Int)
    case malformedResponse

    var description: String {
        switch self {
        case .http(let status): "Apple Music API returned HTTP \(status)"
        case .malformedResponse: "Apple Music API response had no playlist id"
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

    private static func post(_ url: URL, body: Data?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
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
