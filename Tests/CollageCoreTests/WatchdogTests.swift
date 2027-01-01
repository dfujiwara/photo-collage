import CollageCore
import Foundation
import Testing

/// Set from callbacks on other threads.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// When something first happened, set from callbacks on other threads.
private final class Moment: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: ContinuousClock.Instant?
    func mark() { lock.withLock { if instant == nil { instant = .now } } }
    var value: ContinuousClock.Instant? { lock.withLock { instant } }
}

/// Runs `work` after `delay` on a thread of its own rather than a shared GCD queue, so a busy test
/// process (parallel suites saturating the pool) can't hold it back.
private func onOwnThread(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: delay)
        work()
    }
}

// Each test runs its request on a thread of its own and leaves seconds of margin around its timings:
// the watchdog keeps time on a thread of its own, but each test resumes on the shared Swift
// concurrency pool, which the parallel CPU-bound suites can keep busy for a while.
@Suite struct WatchdogTests {
    @Test func returnsTheValueOfARequestThatFinishes() async {
        let result = await Watchdog.run(idleTimeout: .seconds(10)) { (request: Watchdog.Request<Int>) in
            onOwnThread(after: 0.05) { request.finish(42) }
            return {}
        }
        #expect(result == .finished(42))
    }

    @Test func aRequestThatFinishesBeforeReturningIsNotLost() async {
        let result = await Watchdog.run(idleTimeout: .seconds(5)) { (request: Watchdog.Request<String>) in
            request.finish("cached")
            return {}
        }
        #expect(result == .finished("cached"))
    }

    @Test func aStuckRequestTimesOutAndIsCancelled() async {
        let cancelledAt = Moment()
        let started = ContinuousClock.now
        let result = await Watchdog.run(idleTimeout: .milliseconds(200)) { (_: Watchdog.Request<Int>) in
            { cancelledAt.mark() }
        }
        #expect(result == .timedOut)
        // Timed when the watchdog cancels, not when this test resumes: the watchdog keeps its own time,
        // so it cancels on time however busy the shared concurrency pool is, but resuming this test
        // waits for that pool. Well after the timeout, but long before anything would call it hung.
        let waited = cancelledAt.value.map { $0 - started }
        #expect(
            waited.map { $0 >= .milliseconds(200) && $0 < .seconds(2) } == true,
            "cancelled after \(String(describing: waited))")
    }

    @Test func progressKeepsASlowRequestAlive() async {
        // The request runs for three idle timeouts in all, reporting progress in small steps.
        // It runs on its own thread rather than a shared GCD queue, so a busy test process
        // (parallel suites saturating the pool) can't delay it from starting or progressing
        // long enough to look idle; the step is a twentieth of the timeout for the same reason.
        let idleTimeout = Duration.milliseconds(500)
        let started = ContinuousClock.now
        let result = await Watchdog.run(idleTimeout: idleTimeout) { (request: Watchdog.Request<Int>) in
            Thread.detachNewThread {
                while ContinuousClock.now - started < idleTimeout * 3 {
                    Thread.sleep(forTimeInterval: 0.025)
                    request.progress()
                }
                request.finish(7)
            }
            return {}
        }
        #expect(result == .finished(7))
        #expect(ContinuousClock.now - started >= idleTimeout * 3)
    }

    @Test func aLateOrRepeatedFinishIsIgnored() async {
        // The finish is sent once the watchdog has cancelled the request, so it is late however long a
        // busy pool holds the watchdog's timer back.
        let lateFinished = Flag()
        let late = await Watchdog.run(idleTimeout: .milliseconds(100)) { (request: Watchdog.Request<Int>) in
            {
                onOwnThread(after: 0.05) {
                    request.finish(1)
                    lateFinished.set()
                }
            }
        }
        #expect(late == .timedOut)
        let repeated = await Watchdog.run(idleTimeout: .seconds(10)) { (request: Watchdog.Request<Int>) in
            request.finish(1)
            request.finish(2)
            return {}
        }
        #expect(repeated == .finished(1))
        // Let the late finish arrive while the test still runs, so ignoring it is exercised.
        while !lateFinished.isSet { try? await Task.sleep(for: .milliseconds(50)) }
    }
}
