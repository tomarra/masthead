import Foundation
import Testing
@testable import CaptureKit

@Suite("Settings shared with the extensions")
struct CaptureSettingsTests {
    @Test("Written settings read back; a missing or damaged file means the defaults")
    func roundTrip() throws {
        let url = URL.temporaryDirectory.appending(path: "capture-settings-\(UUID().uuidString)/settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(CaptureSettings.read(from: url) == CaptureSettings())
        #expect(CaptureSettings.read(from: nil) == CaptureSettings())
        try CaptureSettings(imageMaxLongEdge: 1800).write(to: url)
        #expect(CaptureSettings.read(from: url).imageMaxLongEdge == 1800)
        try Data("not json".utf8).write(to: url)
        #expect(CaptureSettings.read(from: url) == CaptureSettings())
    }
}
