import Foundation
import MusicKit

/// Library writes through the Apple Music API. MusicKit's `MusicLibrary.add`, `createPlaylist` and
/// `add(_:to:)` are marked unavailable on macOS in the SDK, so the spike calls the REST endpoints
/// they wrap, through `MusicDataRequest` (which attaches the developer and user tokens).
/// Temporary until ED-1158.
enum AppleMusicLibraryAPI {
    private static let base = "https://api.music.apple.com/v1/me/library"

    /// POST /v1/me/library?ids[songs]=<id>. Returns the HTTP status.
    static func addSong(id: String) async throws -> Int {
        var components = URLComponents(string: base)!
        components.queryItems = [URLQueryItem(name: "ids[songs]", value: id)]
        return try await send(components.url!, body: nil)
    }

    /// POST /v1/me/library/playlists. Returns the new library playlist id.
    static func createPlaylist(name: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["attributes": ["name": name]])
        let (_, data) = try await sendReturningData(URL(string: "\(base)/playlists")!, body: body)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let id = (object?["data"] as? [[String: Any]])?.first?["id"] as? String else {
            throw AppleScriptFailure(number: -12, message: "no playlist id in create response")
        }
        return id
    }

    /// POST /v1/me/library/playlists/<id>/tracks. Returns the HTTP status.
    static func addSong(id songID: String, toPlaylist playlistID: String) async throws -> Int {
        let body = try JSONSerialization.data(
            withJSONObject: ["data": [["id": songID, "type": "songs"]]])
        return try await send(URL(string: "\(base)/playlists/\(playlistID)/tracks")!, body: body)
    }

    private static func send(_ url: URL, body: Data?) async throws -> Int {
        try await sendReturningData(url, body: body).status
    }

    private static func sendReturningData(_ url: URL, body: Data?) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let response = try await MusicDataRequest(urlRequest: request).response()
        return (response.urlResponse.statusCode, response.data)
    }
}
