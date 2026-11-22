import Foundation
import Darwin

private final class EpochFixtureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

@main
struct AsyncOperationEpochTestsRunner {
    static func check(_ condition: Bool, _ message: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    static func main() async {
        let epoch = AsyncOperationEpoch()
        check(epoch.activeToken == nil, "Begin with no active run")
        check(epoch.replaceActive() == nil, "A stopped engine must not reserve a restart")
        guard let first = epoch.begin() else {
            check(false, "Reserve the first run")
            return
        }
        check(epoch.activeToken == first && epoch.isCurrent(first) && epoch.isActive(first), "Expose the active run token")
        check(epoch.begin() == nil, "Duplicate Start cannot reserve another run")
        let replacement = epoch.replaceActive()!
        check(epoch.isActive(replacement) && !epoch.isActive(first), "Restart reserves a new token and rejects the old run")
        let stopped = epoch.invalidate()
        check(epoch.activeToken == nil && epoch.isCurrent(stopped) && !epoch.isActive(stopped), "Stop invalidates activity synchronously")
        check(!epoch.isCurrent(first) && !epoch.isActive(first), "Stop rejects the previous token")
        let next = epoch.begin()!
        check(epoch.invalidate(ifCurrent: first) == nil && epoch.isActive(next), "A stale stop cannot invalidate a newer run")
        check(epoch.invalidate(ifCurrent: next) != nil && epoch.activeToken == nil, "The current run can invalidate itself")

        await testQueuedStartCancellation()
        await testOldWritesAfterNewRun()
        await testDelayedRestartCancellation()
        print("PASS: asynchronous engine epoch duplicate-start, queued-start, stale-write, delayed-restart cancellation")
    }

    private static func testQueuedStartCancellation() async {
        let epoch = AsyncOperationEpoch()
        let token = epoch.begin()!
        let queue = DispatchQueue(label: "fixture.queued-start")
        let released = DispatchSemaphore(value: 0)
        let starts = EpochFixtureCounter()
        await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
            queue.async {
                released.wait()
                if epoch.isActive(token) { starts.increment() }
                completion.resume()
            }
            epoch.invalidate()
            released.signal()
        }
        check(starts.value == 0 && epoch.activeToken == nil, "Stop must cancel a start already queued on the engine queue")
    }

    private static func testOldWritesAfterNewRun() async {
        let epoch = AsyncOperationEpoch()
        let oldToken = epoch.begin()!
        let queue = DispatchQueue(label: "fixture.old-write")
        let released = DispatchSemaphore(value: 0)
        let writes = EpochFixtureCounter()
        var newToken: UUID?
        await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
            queue.async {
                released.wait()
                if epoch.isActive(oldToken) { writes.increment() }
                completion.resume()
            }
            epoch.invalidate()
            newToken = epoch.begin()
            released.signal()
        }
        check(writes.value == 0, "A stale callback cannot write into a new run")
        check(newToken != nil && epoch.activeToken == newToken, "Keep the new run active after rejecting an old callback")
    }

    private static func testDelayedRestartCancellation() async {
        let epoch = AsyncOperationEpoch()
        let initialRun = epoch.begin()!
        let reservedRestart = epoch.replaceActive()!
        check(!epoch.isActive(initialRun), "A reserved restart invalidates the initial run")
        let queue = DispatchQueue(label: "fixture.delayed-restart")
        let starts = EpochFixtureCounter()
        await withCheckedContinuation { (completion: CheckedContinuation<Void, Never>) in
            queue.asyncAfter(deadline: .now() + 0.02) {
                if epoch.isActive(reservedRestart) { starts.increment() }
                completion.resume()
            }
            epoch.invalidate()
        }
        check(starts.value == 0 && epoch.activeToken == nil, "Stop invalidates a reserved delayed restart")
        let newRun = epoch.begin()!
        check(!epoch.isActive(reservedRestart) && epoch.isActive(newRun), "A later Start cannot restore the stale restart token")
    }
}
