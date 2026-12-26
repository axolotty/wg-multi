import Foundation

/// A time limit for a blocking call (sudo, the helper, wg-quick).
public enum Deadline {
    /// Runs `work` on its own thread; nil if it has not finished after `seconds`.
    /// The work is not stopped (a root process cannot be killed from the app):
    /// its late result is dropped. Dedicated threads, not GCD (see ProcessRunner).
    public static func run<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = Once(continuation)
            Thread.detachNewThread { once.resume(work()) }
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: seconds)
                once.resume(nil)
            }
        }
    }
}

/// Resumes the continuation with the first value only.
private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

    func resume(_ value: T?) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
