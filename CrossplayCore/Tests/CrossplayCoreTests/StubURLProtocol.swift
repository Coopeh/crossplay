import Foundation
import Synchronization
import Testing

@testable import CrossplayCore

/// Every test that uses `StubURLProtocol` lives in this suite, because the stub is global and `.serialized`
/// runs the suite's tests one at a time.
@Suite(.serialized) enum StubbedNetwork {}

/// A request as the stub saw it, with the body read from its stream.
struct RecordedRequest: Sendable {
    let url: URL
    let method: String
    let headers: [String: String]
    let body: String

    /// The form fields of a url-encoded body.
    var form: [String: String] {
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            fields[parts[0]] = parts[1].removingPercentEncoding
        }
        return fields
    }
}

struct StubReply: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = ""
    /// How long the reply is held back, so concurrent callers overlap.
    var delay: TimeInterval = 0
}

/// Answers every request from a handler and records it.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var handler: (@Sendable (RecordedRequest) -> StubReply)?
        var requests: [RecordedRequest] = []
    }

    private static let state = Mutex(State())

    static func reset(handler: (@Sendable (RecordedRequest) -> StubReply)? = nil) {
        state.withLock { $0 = State(handler: handler) }
    }

    static var requests: [RecordedRequest] { state.withLock { $0.requests } }

    /// A session whose requests all go to the stub.
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recorded = RecordedRequest(
            url: request.url!, method: request.httpMethod ?? "GET",
            headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request))
        let handler = Self.state.withLock { state in
            state.requests.append(recorded)
            return state.handler
        }
        let reply = handler?(recorded) ?? StubReply(status: 500)
        let deliver: @Sendable () -> Void = { [self] in
            let response = HTTPURLResponse(
                url: recorded.url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: deliver)
        } else {
            deliver()
        }
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> String {
        if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A clock the tests move by hand.
final class TestClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_000_000)) {
        current = Mutex(start)
    }

    var now: Date { current.withLock { $0 } }

    func advance(_ seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

/// A token response body.
func tokenBody(access: String, refresh: String? = nil, expiresIn: Int = 3600) -> String {
    let refreshField = refresh.map { ",\"refresh_token\":\"\($0)\"" } ?? ""
    return "{\"access_token\":\"\(access)\",\"token_type\":\"Bearer\",\"expires_in\":\(expiresIn),\"scope\":\"user-read-playback-state\"\(refreshField)}"
}
