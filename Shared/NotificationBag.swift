import Foundation

/// Thread-safe holder that automatically removes NotificationCenter observers on deallocation.
final class NotificationBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    deinit {
        removeAll()
    }

    func add(
        name: Notification.Name,
        object: AnyObject? = nil,
        queue: OperationQueue? = .main,
        using handler: @escaping @Sendable (Notification) -> Void
    ) {
        let token = NotificationCenter.default.addObserver(
            forName: name,
            object: object,
            queue: queue,
            using: handler
        )
        lock.lock()
        tokens.append(token)
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        let currentTokens = tokens
        tokens.removeAll()
        lock.unlock()

        for token in currentTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
