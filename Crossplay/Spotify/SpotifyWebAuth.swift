import AppKit
import AuthenticationServices
import Synchronization

/// Runs the Spotify authorization page in an `ASWebAuthenticationSession` and returns the callback URL.
/// The `crossplay` scheme needs no Info.plist registration: the session intercepts it.
@MainActor
final class SpotifyWebAuth {
    enum Failure: Error {
        case couldNotStart
        case noCallback
    }

    /// Resumes the sign-in continuation once, whichever of the completion handler or a failed start
    /// gets there first.
    private final class Completion: Sendable {
        private let continuation: CheckedContinuation<URL, Error>
        private let finished = Mutex(false)

        init(_ continuation: CheckedContinuation<URL, Error>) {
            self.continuation = continuation
        }

        func finish(_ result: Result<URL, Error>) {
            let first = finished.withLock { done in
                defer { done = true }
                return !done
            }
            if first { continuation.resume(with: result) }
        }
    }

    private final class PresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
        }
    }

    /// The current run's session and its presentation provider (which the session references weakly).
    private var current: (id: UUID, session: ASWebAuthenticationSession, provider: PresentationProvider)?

    func run(url: URL) async throws -> URL {
        let id = UUID()
        defer {
            // A newer run may have replaced this one; only the run that owns them clears them.
            if current?.id == id { current = nil }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let completion = Completion(continuation)
            let session = ASWebAuthenticationSession(
                url: url, callback: .customScheme("crossplay"),
                completionHandler: Self.completionHandler(completion))
            let provider = PresentationProvider()
            session.presentationContextProvider = provider
            session.prefersEphemeralWebBrowserSession = false
            current = (id, session, provider)
            // A session that does not start never calls its handler.
            if !session.start() { completion.finish(.failure(Failure.couldNotStart)) }
        }
    }

    /// Ends the sign-in sheet; the run then fails with the session's cancellation error.
    func cancel() {
        current?.session.cancel()
    }

    /// Built outside the main actor so the handler, which the system calls on its own queue, only
    /// finishes the completion.
    private nonisolated static func completionHandler(_ completion: Completion) -> @Sendable (URL?, Error?) -> Void {
        { url, error in
            if let url {
                completion.finish(.success(url))
            } else {
                completion.finish(.failure(error ?? Failure.noCallback))
            }
        }
    }
}
