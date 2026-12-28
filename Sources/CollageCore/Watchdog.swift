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
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome<Value>, Never>?
        private var resolved = false
        private var lastActivity = ContinuousClock.now
        private var watcher: Task<Void, Never>?

        fileprivate init() {}

        public func progress() {
            lock.withLock { lastActivity = .now }
        }

        public func finish(_ value: Value) {
            _ = resolve(.finished(value))
        }

        fileprivate func attach(_ continuation: CheckedContinuation<Outcome<Value>, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        fileprivate func watch(_ task: Task<Void, Never>) {
            let finished = lock.withLock {
                watcher = task
                return resolved
            }
            if finished { task.cancel() }
        }

        fileprivate var idleSince: ContinuousClock.Instant? {
            lock.withLock { resolved ? nil : lastActivity }
        }

        /// Settles the outcome once; returns false if it was already settled.
        fileprivate func resolve(_ outcome: Outcome<Value>) -> Bool {
            let (continuation, watcher): (CheckedContinuation<Outcome<Value>, Never>?, Task<Void, Never>?)
            (continuation, watcher) = lock.withLock {
                guard !resolved else { return (nil, nil) }
                resolved = true
                defer { self.continuation = nil }
                return (self.continuation, self.watcher)
            }
            guard let continuation else { return false }
            watcher?.cancel()
            continuation.resume(returning: outcome)
            return true
        }
    }

    /// Starts the request with `start`, which returns how to cancel it. Returns the request's
    /// value, or `.timedOut` (after calling the cancel function) once it has been idle too long.
    public static func run<Value: Sendable>(
        idleTimeout: Duration, start: (Request<Value>) -> @Sendable () -> Void
    ) async -> Outcome<Value> {
        let request = Request<Value>()
        return await withCheckedContinuation { continuation in
            request.attach(continuation)
            let cancel = start(request)
            request.watch(Task {
                while let idleSince = request.idleSince {
                    let deadline = idleSince + idleTimeout
                    if ContinuousClock.now >= deadline {
                        if request.resolve(.timedOut) { cancel() }
                        return
                    }
                    do {
                        try await Task.sleep(until: deadline, clock: .continuous)
                    } catch {
                        return
                    }
                }
            })
        }
    }
}

extension Watchdog.Outcome: Equatable where Value: Equatable {}
