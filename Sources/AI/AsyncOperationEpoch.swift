import Foundation

/// Invalidates queued work immediately, before serial-queue cleanup can run.
final class AsyncOperationEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var token = UUID()
    private var active = false

    var activeToken: UUID? {
        lock.lock()
        defer { lock.unlock() }
        return active ? token : nil
    }

    func begin() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { return nil }
        token = UUID()
        active = true
        return token
    }

    /// Reserve a replacement only while a run is active.
    func replaceActive() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return nil }
        token = UUID()
        return token
    }

    @discardableResult
    func invalidate() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        token = UUID()
        active = false
        return token
    }

    func isCurrent(_ candidate: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return token == candidate
    }

    @discardableResult
    func invalidate(ifCurrent candidate: UUID) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard token == candidate else { return nil }
        token = UUID()
        active = false
        return token
    }

    func isActive(_ candidate: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return active && token == candidate
    }
}
