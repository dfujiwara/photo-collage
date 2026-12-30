import Foundation

/// Runs a callback-based request (such as an iCloud download) that may stall, giving up once it
/// has gone `idleTimeout` without finishing or reporting progress. A slow download that keeps
/// making progress is never cut off; a stuck one doesn't hang the command.
public enum Watchdog {
    public enum Outcome<Value: Sendable>: Sendable {
        case finished(Value)
        case timedOut
    }

    /// Handed to the request: call `progress()` whenever it makes headway and `finish(_:)` once
    /// it is done. Calls after the first `finish`, or after a timeout, are ignored. Thread-safe.
    public final class Request<Value: Sendable>: @unchecked Sendable {
        /// Guards the state below, and wakes the watcher when the request settles.
        private let condition = NSCondition()
        private var continuation: CheckedContinuation<Outcome<Value>, Never>?
        private var resolved = false
        private var lastActivity = ContinuousClock.now

        fileprivate init() {}

        public func progress() {
            condition.withLock { lastActivity = .now }
        }

        public func finish(_ value: Value) {
            _ = resolve(.finished(value))
        }

        fileprivate func attach(_ continuation: CheckedContinuation<Outcome<Value>, Never>) {
            condition.withLock { self.continuation = continuation }
        }

        /// Waits, on the calling thread, until the request settles or has been idle for `idleTimeout`;
        /// in that case settles it as timed out and calls `cancel`.
        fileprivate func watch(idleTimeout: Duration, cancel: () -> Void) {
            condition.lock()
            while !resolved {
                let deadline = lastActivity + idleTimeout
                let left = ContinuousClock.now.duration(to: deadline)
                if left <= .zero { break }
                let seconds = Double(left.components.seconds) + Double(left.components.attoseconds) * 1e-18
                _ = condition.wait(until: Date(timeIntervalSinceNow: seconds))
            }
            condition.unlock()
            if resolve(.timedOut) { cancel() }
        }

        /// Settles the outcome once; returns false if it was already settled.
        fileprivate func resolve(_ outcome: Outcome<Value>) -> Bool {
            let continuation: CheckedContinuation<Outcome<Value>, Never>? = condition.withLock {
                guard !resolved else { return nil }
                resolved = true
                condition.broadcast()
                defer { self.continuation = nil }
                return self.continuation
            }
            guard let continuation else { return false }
            continuation.resume(returning: outcome)
            return true
        }
    }

    /// Starts the request with `start`, which returns how to cancel it. Returns the request's
    /// value, or `.timedOut` (after calling the cancel function) once it has been idle too long.
    /// The idle time is kept on a thread of the watchdog's own, not the shared concurrency pool, so
    /// a process busy with other work still cancels a stuck request on time.
    public static func run<Value: Sendable>(
        idleTimeout: Duration, start: (Request<Value>) -> @Sendable () -> Void
    ) async -> Outcome<Value> {
        let request = Request<Value>()
        return await withCheckedContinuation { continuation in
            request.attach(continuation)
            let cancel = start(request)
            Thread.detachNewThread { request.watch(idleTimeout: idleTimeout, cancel: cancel) }
        }
    }
}

extension Watchdog.Outcome: Equatable where Value: Equatable {}
