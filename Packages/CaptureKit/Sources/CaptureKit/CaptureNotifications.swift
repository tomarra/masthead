import Foundation

/// A Darwin notification `CaptureStore.save` posts, so a running app imports a capture right away
/// instead of on its next return to the foreground. It carries no data.
public enum CaptureNotifications {
    public static let name = "com.tomarra.masthead.captures-changed"

    public static func post() {
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Yields each time any process saves a capture, until the stream's task is cancelled.
    public static func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let box = Box(continuation)
            let observer = Unmanaged.passRetained(box).toOpaque()
            CFNotificationCenterAddObserver(center, observer, { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<Box>.fromOpaque(observer).takeUnretainedValue().continuation.yield()
            }, name as CFString, nil, .deliverImmediately)
            let token = UInt(bitPattern: observer)
            continuation.onTermination = { _ in
                guard let observer = UnsafeMutableRawPointer(bitPattern: token) else { return }
                CFNotificationCenterRemoveObserver(center, observer, CFNotificationName(name as CFString), nil)
                Unmanaged<Box>.fromOpaque(observer).release()
            }
        }
    }

    private static var center: CFNotificationCenter { CFNotificationCenterGetDarwinNotifyCenter() }

    private final class Box: Sendable {
        let continuation: AsyncStream<Void>.Continuation
        init(_ continuation: AsyncStream<Void>.Continuation) { self.continuation = continuation }
    }
}
