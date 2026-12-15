import Foundation

/// A FIFO queue for writes that must never make the calling thread (the UI) wait behind a long transaction (#138).
///
/// The write handle of `SQLiteConnection` is serialized by a lock, and an inference run holds it for the whole of
/// its transaction. A user edit made on the main thread used to wait on that lock, so the app froze until the run
/// committed. This works like a JavaScript event loop handing work to a Web Worker: the caller never blocks; it
/// posts a job and gets its result back later as a callback on its own queue.
///
/// * Fast path: when the write handle is free and nothing is queued, the job runs at once on the caller's thread
///   and its completion is called before `submit` returns, so an edit made while idle shows up immediately.
/// * Otherwise the job is queued and run on a background serial queue as soon as the handle is free (the end of the
///   inference transaction), in submission order; its completion is then delivered on `callbackQueue`.
///
/// Queued jobs run after the transaction holding the handle commits, which is exactly when they used to run when
/// the caller waited for it, so what ends up in the database is the same as before; only the waiting moved.
public final class WriteQueue: @unchecked Sendable {
    private let db: SQLiteConnection
    private let worker = DispatchQueue(label: "hht.store.writes", qos: .userInitiated)
    private let lock = NSLock()
    private var queued = 0

    /// Called on `callbackQueue` whenever the number of queued (not yet run) jobs changes.
    public var onPendingChange: ((Int) -> Void)?
    /// Where completions of queued jobs and `onPendingChange` are delivered.
    public var callbackQueue: DispatchQueue

    public init(db: SQLiteConnection, callbackQueue: DispatchQueue = .main) {
        self.db = db
        self.callbackQueue = callbackQueue
    }

    /// Jobs waiting for the write handle.
    public var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return queued
    }

    /// Run `job` now if the write handle is free, otherwise queue it. Never waits for the handle.
    /// Returns true when the job already ran (and `completion` was already called) on this thread.
    @discardableResult
    public func submit<T>(_ job: @escaping () throws -> T,
                          completion: @escaping (Result<T, Error>) -> Void = { _ in }) -> Bool {
        lock.lock()
        let idleQueue = queued == 0
        lock.unlock()
        // keep submission order: never overtake a job that is still queued
        if idleQueue {
            var result: Result<T, Error>?
            if db.ifIdle({ result = Result { try job() } }) != nil, let result {
                completion(result)
                return true
            }
        }
        lock.lock()
        queued += 1
        let n = queued
        lock.unlock()
        notify(n)
        worker.async { [self] in
            // waits here, off the caller's thread, while a transaction holds the handle
            let result = Result { try db.transaction { try job() } }
            lock.lock()
            queued -= 1
            let n = queued
            lock.unlock()
            callbackQueue.async {
                completion(result)
                self.onPendingChange?(n)
            }
        }
        return false
    }

    /// Block until every queued job has run (tests, and work that must see every edit first).
    /// Completions are delivered on `callbackQueue` afterwards; do not call this from that queue's own thread
    /// expecting them to have run.
    public func waitUntilIdle() { worker.sync {} }

    private func notify(_ n: Int) {
        callbackQueue.async { self.onPendingChange?(n) }
    }
}
