import Foundation
@testable import GitHubKit

/// Replays recorded responses in order and keeps every request for inspection.
final class RecordedTransport: HTTPTransport, @unchecked Sendable {
    struct Exchange {
        let method: String
        let path: String
        let status: Int
        let recording: String?
        let headers: [String: String]

        init(_ method: String, _ path: String, status: Int = 200, recording: String?, headers: [String: String] = [:]) {
            self.method = method
            self.path = path
            self.status = status
            self.recording = recording
            self.headers = headers
        }
    }

    enum Mismatch: Error, CustomStringConvertible {
        case unexpected(String)
        var description: String { if case .unexpected(let s) = self { s } else { "" } }
    }

    private let lock = NSLock()
    private var pending: [Exchange]
    private(set) var requests: [URLRequest] = []

    init(_ exchanges: [Exchange]) {
        pending = exchanges
    }

    var isExhausted: Bool { lock.withLock { pending.isEmpty } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let exchange: Exchange = try lock.withLock {
            requests.append(request)
            guard !pending.isEmpty else { throw Mismatch.unexpected("no recording left for \(request.httpMethod ?? "") \(request.url!.path())") }
            return pending.removeFirst()
        }
        let path = request.url!.path(percentEncoded: true)
        guard request.httpMethod == exchange.method, path == exchange.path else {
            throw Mismatch.unexpected("expected \(exchange.method) \(exchange.path), got \(request.httpMethod ?? "") \(path)")
        }
        let data = try exchange.recording.map(Self.recording) ?? Data()
        let response = HTTPURLResponse(url: request.url!, statusCode: exchange.status, httpVersion: "HTTP/2", headerFields: exchange.headers)!
        return (data, response)
    }

    static func recording(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Recordings")!
        return try Data(contentsOf: url)
    }
}

extension URLRequest {
    /// The decoded JSON body.
    var json: [String: Any] {
        (try? JSONSerialization.jsonObject(with: httpBody ?? Data())) as? [String: Any] ?? [:]
    }

    /// GraphQL `variables` from the body.
    var variables: [String: Any] {
        json["variables"] as? [String: Any] ?? [:]
    }
}
