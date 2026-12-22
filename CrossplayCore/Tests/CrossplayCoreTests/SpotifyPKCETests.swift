import Foundation
import Testing

@testable import CrossplayCore

struct SpotifyPKCETests {
    @Test func challengeMatchesTheRFC7636Vector() {
        let challenge = SpotifyPKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func verifierIs64UnreservedCharacters() {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        for _ in 0..<20 {
            let verifier = SpotifyPKCE.makeVerifier()
            #expect(verifier.count == 64)
            #expect(verifier.allSatisfy(allowed.contains))
        }
        #expect(SpotifyPKCE.makeVerifier() != SpotifyPKCE.makeVerifier())
    }

    @Test func authorizeURLCarriesTheRequiredQueryItems() throws {
        let request = SpotifyPKCE.authorizeRequest(clientID: "abc123")
        let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
        #expect(components.host == "accounts.spotify.com")
        #expect(components.path == "/authorize")
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["client_id"] == "abc123")
        #expect(items["response_type"] == "code")
        #expect(items["redirect_uri"] == "crossplay://callback")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == SpotifyPKCE.challenge(for: request.verifier))
        #expect(items["scope"] == "user-read-playback-state")
        #expect(items["state"] == request.state)
        #expect(request.state.count == 32)
        #expect(items["client_secret"] == nil)
    }

    @Test func callbackGivesTheCode() throws {
        let url = URL(string: "crossplay://callback?code=XYZ&state=s1")!
        #expect(try SpotifyPKCE.code(from: url, expectedState: "s1") == "XYZ")
    }

    @Test func callbackWithAnotherStateIsRejected() {
        let url = URL(string: "crossplay://callback?code=XYZ&state=other")!
        #expect(throws: SpotifyAuthError.stateMismatch) { try SpotifyPKCE.code(from: url, expectedState: "s1") }
    }

    @Test func callbackWithAnErrorReportsIt() {
        let url = URL(string: "crossplay://callback?error=access_denied&state=s1")!
        #expect(throws: SpotifyAuthError.denied("access_denied")) {
            try SpotifyPKCE.code(from: url, expectedState: "s1")
        }
    }

    @Test func callbackWithoutACodeIsRejected() {
        let url = URL(string: "crossplay://callback?state=s1")!
        #expect(throws: SpotifyAuthError.missingCode) { try SpotifyPKCE.code(from: url, expectedState: "s1") }
    }
}

struct SpotifyTokensTests {
    private let now = Date(timeIntervalSince1970: 5000)

    @Test func decodesATokenResponse() throws {
        let tokens = try SpotifyTokens.decode(
            tokenResponse: Data(tokenBody(access: "a1", refresh: "r1").utf8), now: now, previousRefreshToken: nil)
        #expect(tokens.accessToken == "a1")
        #expect(tokens.refreshToken == "r1")
        #expect(tokens.expiresAt == now.addingTimeInterval(3600))
        #expect(tokens.scope == "user-read-playback-state")
    }

    @Test func keepsThePreviousRefreshTokenWhenTheResponseHasNone() throws {
        let tokens = try SpotifyTokens.decode(
            tokenResponse: Data(tokenBody(access: "a2").utf8), now: now, previousRefreshToken: "old")
        #expect(tokens.refreshToken == "old")
    }

    @Test func aResponseWithNoRefreshTokenAtAllIsMalformed() {
        #expect(throws: SpotifyAPIError.malformed) {
            try SpotifyTokens.decode(
                tokenResponse: Data(tokenBody(access: "a2").utf8), now: now, previousRefreshToken: nil)
        }
    }
}
