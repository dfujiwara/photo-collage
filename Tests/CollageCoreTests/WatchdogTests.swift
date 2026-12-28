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

@Suite struct WatchdogTests {
    @Test func returnsTheValueOfARequestThatFinishes() async {
        let result = await Watchdog.run(idleTimeout: .seconds(5)) { (request: Watchdog.Request<Int>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { request.finish(42) }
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
        let cancelled = Flag()
        let started = ContinuousClock.now
        let result = await Watchdog.run(idleTimeout: .milliseconds(200)) { (_: Watchdog.Request<Int>) in
            { cancelled.set() }
        }
        #expect(result == .timedOut)
        #expect(cancelled.isSet)
        #expect(ContinuousClock.now - started < .seconds(2))
    }

    @Test func progressKeepsASlowRequestAlive() async {
        let result = await Watchdog.run(idleTimeout: .milliseconds(300)) { (request: Watchdog.Request<Int>) in
            DispatchQueue.global().async {
                for _ in 0..<6 {
                    Thread.sleep(forTimeInterval: 0.1)
                    request.progress()
                }
                request.finish(7)
            }
            return {}
        }
        #expect(result == .finished(7))
    }

    @Test func aLateOrRepeatedFinishIsIgnored() async {
        let late = await Watchdog.run(idleTimeout: .milliseconds(100)) { (request: Watchdog.Request<Int>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { request.finish(1) }
            return {}
        }
        #expect(late == .timedOut)
        let repeated = await Watchdog.run(idleTimeout: .seconds(5)) { (request: Watchdog.Request<Int>) in
            request.finish(1)
            request.finish(2)
            return {}
        }
        #expect(repeated == .finished(1))
        try? await Task.sleep(for: .milliseconds(400))
    }
}
