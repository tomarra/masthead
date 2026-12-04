import Foundation
import Testing
@testable import GitHubKit

struct BinaryBlobTests {
    @Test func decodesBinaryAndRejectsSizeMismatch() async throws {
        let oid = String(repeating: "a", count: 40)
        let client = GitHubClient(token: "test", transport: BlobTransport(size: 4))
        #expect(try await client.binaryBlob(oid: oid) == Data([0, 1, 2, 255]))
        let invalid = GitHubClient(token: "test", transport: BlobTransport(size: 5))
        await #expect(throws: GitHubError.self) { try await invalid.binaryBlob(oid: oid) }
    }
}
private struct BlobTransport: HTTPTransport {
    let size: Int
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data = try JSONSerialization.data(withJSONObject: ["encoding": "base64", "size": size, "content": "AAEC/w==\n"])
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
