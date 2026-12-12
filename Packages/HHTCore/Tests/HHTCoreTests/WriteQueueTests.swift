import Foundation
import Testing
@testable import HHTCore

/// User edits must never make the caller wait while inference holds the write handle (#138).
@Suite("Write queue during a long transaction")
struct WriteQueueTests {

    private func fileStore() throws -> (TravelStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hht-writes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try TravelStore(path: dir.appendingPathComponent("travel.sqlite").path), dir)
    }

    /// Completions go to a private queue: the test thread blocks on semaphores, so the main queue would never run.
    private func queue(_ store: TravelStore) -> DispatchQueue {
        let q = DispatchQueue(label: "test.callbacks")
        store.writes.callbackQueue = q
        return q
    }

    /// Runs `during` while another thread holds the write handle in a transaction, then lets it commit.
    private func whileWriting(_ store: TravelStore, _ during: () throws -> Void) throws {
        let inside = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        Thread {
            try? store.db.transaction {
                try store.setMeta("run", "inference")
                inside.signal()
                release.wait()
            }
            done.signal()
        }.start()
        inside.wait()
        defer { release.signal(); done.wait() }
        try during()
    }

    @Test func runsAtOnceWhenIdle() throws {
        let (store, dir) = try fileStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = queue(store)
        var got: Result<Int, Error>?
        let ranNow = store.writes.submit({ try store.setMeta("k", "v"); return 7 }) { got = $0 }
        #expect(ranNow)
        #expect(try got?.get() == 7)          // completion already called, on this thread
        #expect(store.meta("k") == "v")
        #expect(store.writes.pendingCount == 0)
    }

    @Test func queuesWithoutWaitingAndKeepsOrder() throws {
        let (store, dir) = try fileStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let callbacks = queue(store)
        let lock = NSLock()
        var completed: [Int] = []
        try whileWriting(store) {
            let t0 = Date()
            for i in 1...3 {
                let ranNow = store.writes.submit({ try store.setMeta("order", (store.meta("order") ?? "") + "\(i)") }) { _ in
                    lock.lock(); completed.append(i); lock.unlock()
                }
                #expect(!ranNow)
            }
            #expect(Date().timeIntervalSince(t0) < 1)   // the caller never waited for the transaction
            #expect(store.writes.pendingCount == 3)
            #expect(store.meta("order") == nil)          // nothing written before the run commits
        }
        store.writes.waitUntilIdle()
        callbacks.sync {}
        #expect(store.meta("order") == "123")
        #expect(store.meta("run") == "inference")       // written after the run, not lost or overwritten by it
        #expect(completed == [1, 2, 3])
        #expect(store.writes.pendingCount == 0)
        #expect(store.writes.submit({ try store.setMeta("k", "v") }))   // drained: direct again
    }

    @Test func aQueuedFailureReachesItsCompletionAndRollsBack() throws {
        let (store, dir) = try fileStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let callbacks = queue(store)
        struct Boom: Error {}
        var failed = false
        try whileWriting(store) {
            store.writes.submit({ try store.setMeta("half", "done"); throw Boom() }) { r in
                if case .failure = r { failed = true }
            }
        }
        store.writes.waitUntilIdle()
        callbacks.sync {}
        #expect(failed)
        #expect(store.meta("half") == nil)
    }

    @Test func aCostSavedDuringARunIsKept() throws {
        let (store, dir) = try fileStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let callbacks = queue(store)
        let edit = EditService(store: store)
        let e = Expense(timestamp: Date(), amount: 3.5, currency: "USD", category: .other)
        try whileWriting(store) {
            #expect(!store.writes.submit({ try edit.saveExpense(e) }))
        }
        store.writes.waitUntilIdle()
        callbacks.sync {}
        #expect(try store.expenses(from: .distantPast, to: .distantFuture).map(\.id) == [e.id])
    }
}
