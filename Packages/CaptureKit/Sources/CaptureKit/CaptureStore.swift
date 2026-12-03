import Foundation
#if os(macOS)
import Security
#endif

/// Pending captures in the App Group container, one folder each:
///
///     <container>/Captures/
///         <capture uuid>/
///             capture.json        the `PendingCapture`
///             <image>.webp        each of its images
///         .staging/               folders being written or removed; never listed
///
/// A capture is written into `.staging` and then renamed into place, and removed by renaming it back
/// out before deleting, so a reader in another process sees a whole capture or none of it. Any
/// number of extensions and the app can save, list and remove at the same time.
public struct CaptureStore: Sendable {
    public static let appGroupIdentifier = "group.com.tomarra.masthead"
    public static let manifestName = "capture.json"
    static let stagingName = ".staging"

    public enum Problem: Error, Equatable {
        /// An image filename isn't a bare, unique `.webp` name.
        case invalidImageFilename(String)
        /// A listed image has no data, or data was given for an image the capture doesn't list.
        case imagesDontMatch
        /// The data isn't WebP. The hand-off only takes images MediaKit already converted.
        case notWebP(String)
    }

    /// The `Captures` folder.
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The store in the shared App Group container. Nil when this process isn't entitled to the
    /// group, such as an ad hoc signed test build.
    public static func shared() -> CaptureStore? {
        guard isEntitledToAppGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        else { return nil }
        return CaptureStore(directory: container.appending(path: "Captures", directoryHint: .isDirectory))
    }

    // MARK: Saving

    /// Writes the capture and its images, then tells the app (`CaptureNotifications`).
    /// `images` maps each `capture.images` filename to its WebP bytes.
    public func save(_ capture: PendingCapture, images: [String: Data]) throws {
        try Self.validate(capture, images: images)
        let fm = FileManager.default
        let staging = directory.appending(path: Self.stagingName, directoryHint: .isDirectory)
        let folder = staging.appending(path: "\(capture.id.uuidString)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            for image in capture.images {
                try images[image.filename]!.write(to: folder.appending(path: image.filename))
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(capture).write(to: folder.appending(path: Self.manifestName))
            // Saving the same id again replaces the earlier capture.
            try? remove(capture.id)
            try fm.moveItem(at: folder, to: url(for: capture.id))
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        CaptureNotifications.post()
    }

    static func validate(_ capture: PendingCapture, images: [String: Data]) throws {
        var seen = Set<String>()
        for image in capture.images {
            let name = image.filename
            guard isSafeFilename(name), name.lowercased().hasSuffix(".webp"), name != manifestName,
                  seen.insert(name.lowercased()).inserted
            else { throw Problem.invalidImageFilename(name) }
            guard let data = images[name] else { throw Problem.imagesDontMatch }
            guard isWebP(data) else { throw Problem.notWebP(name) }
        }
        guard images.count == capture.images.count else { throw Problem.imagesDontMatch }
    }

    static func isSafeFilename(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains(":")
    }

    /// `RIFF` <size> `WEBP`.
    static func isWebP(_ data: Data) -> Bool {
        data.count >= 12 && data.prefix(4) == Data("RIFF".utf8) && data.dropFirst(8).prefix(4) == Data("WEBP".utf8)
    }

    // MARK: Reading

    /// Every complete capture, oldest first. A folder whose manifest won't decode is skipped, not
    /// deleted, so a newer extension's capture waits for a newer app.
    public func pending() -> [PendingCapture] {
        purgeStaging()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return names.compactMap { name -> PendingCapture? in
            guard let id = UUID(uuidString: name),
                  let data = try? Data(contentsOf: url(for: id).appending(path: Self.manifestName)),
                  let capture = try? decoder.decode(PendingCapture.self, from: data),
                  capture.id == id
            else { return nil }
            return capture
        }
        .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    /// An image's bytes, as saved.
    public func imageData(_ filename: String, for id: PendingCapture.ID) throws -> Data {
        guard Self.isSafeFilename(filename), filename != Self.manifestName else {
            throw Problem.invalidImageFilename(filename)
        }
        return try Data(contentsOf: url(for: id).appending(path: filename))
    }

    // MARK: Removing

    /// Removes an imported capture. Removing one that's already gone succeeds.
    public func remove(_ id: PendingCapture.ID) throws {
        let fm = FileManager.default
        let staging = directory.appending(path: Self.stagingName, directoryHint: .isDirectory)
        let doomed = staging.appending(path: "\(id.uuidString)-\(UUID().uuidString)-removed", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try fm.moveItem(at: url(for: id), to: doomed)
        } catch where !fm.fileExists(atPath: url(for: id).path()) {
            return  // already gone, perhaps removed by another process
        }
        try fm.removeItem(at: doomed)
    }

    private func url(for id: PendingCapture.ID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    /// Clears staging folders left by a writer that crashed. A live save takes well under an hour.
    private func purgeStaging(olderThan age: TimeInterval = 3600) {
        let fm = FileManager.default
        let staging = directory.appending(path: Self.stagingName, directoryHint: .isDirectory)
        let items = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for item in items {
            let created = (try? item.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if created < Date.now.addingTimeInterval(-age) { try? fm.removeItem(at: item) }
        }
    }

    // MARK: Entitlement

    /// iOS returns no container without the entitlement. macOS returns one anyway and asks the user
    /// for access when it's touched, so check the entitlement first.
    private static var isEntitledToAppGroup: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
        else { return false }
        return (value as? [String])?.contains(appGroupIdentifier) == true
        #else
        return true
        #endif
    }
}
