import Foundation
import Testing
import WatchLink
@testable import HHTCore

private let t0 = Trajectory.date("2026-09-16 08:00")
private let cafe = Coordinate(39.952_437, -75.179_051)

private func tempFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)/stamps.json")
}

@Suite("Apple Watch stamps: the iPhone side (issue #98)")
struct WatchStampIngestTests {
    private func store(pointAt time: Date? = nil) throws -> (TravelStore, EditService) {
        let store = try TravelStore.inMemory()
        if let time { _ = try store.insertPoint(RawPoint(timestamp: time, coordinate: cafe, horizontalAccuracy: 12)) }
        return (store, EditService(store: store))
    }

    @Test func keepsTheWatchsIDTimeAndZone() throws {
        let (store, edit) = try store()
        let received = t0.addingTimeInterval(3 * 3_600)
        let r = try edit.receiveWatchStamp(id: "w1", at: t0, timeZone: "Asia/Tokyo", receivedAt: received)
        #expect(r.isNew)
        let s = try #require(try store.stamp("w1"))
        #expect(s.timestamp == t0 && s.timeZone == "Asia/Tokyo" && s.source == .appleWatch)
        #expect(s.createdAt > s.timestamp)      // when it was written stays apart from when it was tapped
        #expect(try store.auditLog(entityID: "w1").map(\.action) == ["create"])
    }

    @Test func aResendIsTheSameStampEvenAfterItWasRemoved() throws {
        let (store, edit) = try store()
        _ = try edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: t0)
        #expect(try !edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: t0.addingTimeInterval(900)).isNew)
        #expect(try store.stamps(from: .distantPast, to: .distantFuture).count == 1)
        // removed on the iPhone before the receipt got through: the resend must not bring it back
        try edit.deleteStamp("w1")
        #expect(try !edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: t0).isNew)
        #expect(try store.stamps(from: .distantPast, to: .distantFuture).isEmpty)
    }

    @Test func aPromptStampGetsTheSameCoarseLocationAsAnIPhoneStamp() throws {
        let fixTime = t0.addingTimeInterval(-20)
        let (store, edit) = try store(pointAt: fixTime)
        let watch = try edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: t0.addingTimeInterval(2)).stamp
        let phone = Stamp.make(at: t0, fix: cafe, fixAccuracy: 12, fixTime: fixTime)
        #expect(watch.coordinate == phone.coordinate && watch.coordinate != nil)
        #expect(watch.uncertainty == phone.uncertainty && watch.fixAge == phone.fixAge)

        // a newer fix at hand wins; one from after the tap is not where the tap was
        let near = Coordinate(39.96, -75.18)
        let newer = try edit.receiveWatchStamp(id: "w2", at: t0, timeZone: nil, receivedAt: t0,
                                               fix: (near, 10, t0.addingTimeInterval(-5))).stamp
        #expect(newer.coordinate == near)
        let after = try edit.receiveWatchStamp(id: "w3", at: t0, timeZone: nil, receivedAt: t0.addingTimeInterval(9),
                                               fix: (near, 10, t0.addingTimeInterval(8))).stamp
        #expect(after.coordinate == phone.coordinate)
        #expect(try store.stamps(from: t0, to: t0).count == 3)
    }

    @Test func aLateStampClaimsNoLocation() throws {
        let (_, edit) = try store(pointAt: t0)
        let late = t0.addingTimeInterval(EditService.watchFixWindow + 1)
        let s = try edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: late, fix: (cafe, 5, t0)).stamp
        #expect(s.coordinate == nil && s.uncertainty == nil && s.fixAge == nil)
    }

    /// Synced hours later, after the day was already inferred: it still finds the stop it was tapped at.
    @Test func aLateStampStillPlacesItsShortStop() throws {
        var tr = Trajectory(start: Trajectory.date("2026-09-16 07:00"), at: Philly.home)
        tr.stay(minutes: 60)
        tr.move(to: cafe, speed: 1.4, activity: .walking)
        let tap = tr.t.addingTimeInterval(60)
        tr.stay(minutes: 3, denseMinutes: 3, drift: 8)
        tr.move(to: Philly.penn, speed: 1.4, activity: .walking)
        tr.stay(minutes: 120)
        let store = try makeStore(tr)
        let engine = InferenceEngine(store: store)
        try engine.processNew(now: tr.t)
        #expect(try store.allVisits().count == 2)

        _ = try EditService(store: store).receiveWatchStamp(id: "w1", at: tap, timeZone: nil, receivedAt: tr.t)
        let w = engine.config.stampSearchWindow
        try engine.process(from: tap.addingTimeInterval(-w), to: tap.addingTimeInterval(w), now: tr.t)
        let visits = try store.allVisits()
        #expect(visits.count == 3)
        #expect(try store.stamp("w1")?.visitID == visits[1].id)
        #expect(Geo.distance(visits[1].coordinate, cafe) < 30)
    }

    @Test func stampsFromBeforeV11CameFromTheIPhone() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v10-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let db = try SQLiteConnection(path: url.path)
            for m in Schema.migrations.prefix(10) { try db.execute(m) }
            try db.setUserVersion(10)
            try db.run("INSERT INTO stamps(id, ts, deleted, created_at, updated_at) VALUES ('old', ?, 0, ?, ?)", t0, t0, t0)
        }
        let store = try TravelStore(path: url.path)
        #expect(store.schemaVersion == Schema.migrations.count)
        #expect(try store.stamp("old")?.source == .iPhone)
    }

    @Test func exportsSayWhereAndWhenAStampWasRecorded() throws {
        let (store, edit) = try store()
        _ = try edit.receiveWatchStamp(id: "w1", at: t0, timeZone: nil, receivedAt: t0)
        _ = try edit.addStamp(at: t0.addingTimeInterval(60), fix: nil, fixAccuracy: nil, fixTime: nil)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try Exporter(store: store).exportBundle(to: dir)
        let lines = try String(contentsOf: folder.appendingPathComponent("stamps.csv"), encoding: .utf8)
            .split(whereSeparator: \.isNewline).map(String.init)
        #expect(lines[0].hasSuffix("visit_id,note,source,recorded_ts,recorded_utc"))     // new columns come last
        #expect(lines[1].contains("apple_watch") && lines[2].contains("iphone"))
    }
}

@Suite("Apple Watch stamps: the watch side (issue #98)")
struct StampOutboxTests {
    @Test func aStampWaitsUntilTheIPhoneConfirmsIt() throws {
        var box = StampOutbox()
        let a = box.tap(at: t0, timeZone: "America/New_York").stamp
        #expect(box.latest?.state == .saved && box.unsynced == [a])
        box.apply(StampReceipt(saved: ["someone-else"]))
        #expect(box.unsynced == [a])
        box.apply(StampReceipt(saved: [a.id]))
        #expect(box.latest?.state == .synced && box.unsynced.isEmpty)
    }

    @Test func aDoubleTapIsOneStampButALaterOneIsNot() {
        var box = StampOutbox()
        let a = box.tap(at: t0)
        let again = box.tap(at: t0.addingTimeInterval(StampOutbox.repeatWindow))
        #expect(a.isNew && !again.isNew && again.stamp == a.stamp)
        // also right after it synced, and not when the clock was set back
        box.apply(StampReceipt(saved: [a.stamp.id]))
        #expect(!box.tap(at: t0.addingTimeInterval(5)).isNew)
        #expect(box.tap(at: t0.addingTimeInterval(-3_600)).isNew)
        #expect(StampOutbox.repeatWindow == EditService.stampRepeatWindow)
    }

    @Test func failuresKeepTheStampAndNeverUndoAConfirmation() {
        var box = StampOutbox()
        let a = box.tap(at: t0).stamp, b = box.tap(at: t0.addingTimeInterval(60)).stamp
        box.deliveryFailed([a.id])
        #expect(box.hasFailures && box.unsynced == [a, b])
        box.retrying()
        #expect(!box.hasFailures && box.unsynced == [a, b])
        box.apply(StampReceipt(saved: [b.id], failed: [a.id]))
        #expect(box.unsynced == [a] && box.hasFailures)
        box.deliveryFailed([b.id])              // an older, slower copy of the same delivery
        #expect(box.latest?.state == .synced)
    }

    @Test func onlyTheNewestConfirmedStampIsKept() {
        var box = StampOutbox()
        let all = (0..<4).map { box.tap(at: t0.addingTimeInterval(Double($0) * 60)).stamp }
        box.apply(StampReceipt(saved: [all[0].id, all[2].id, all[3].id]))
        #expect(box.entries.map(\.id) == [all[1].id, all[3].id])
    }

    @Test func theQueueSurvivesARestart() throws {
        let url = tempFile()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(StampOutbox.read(from: url).entries.isEmpty)
        var box = StampOutbox()
        _ = box.tap(at: Date())
        box.deliveryFailed(box.unsynced.map(\.id))
        try box.write(to: url)
        #expect(StampOutbox.read(from: url) == box)
    }

    @Test func anUnreadableQueueIsSetAsideNotOverwritten() throws {
        let url = tempFile(), dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try StampOutbox().write(to: url)
        try Data("not json".utf8).write(to: url)
        var box = StampOutbox.read(from: url)
        _ = box.tap(at: t0)
        try box.write(to: url)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(files.count == 2)
        #expect(files.contains { (try? String(contentsOf: $0, encoding: .utf8)) == "not json" })
    }

    @Test func messagesRoundTripAndUnknownOnesAreIgnored() throws {
        let s = [WatchStamp(timestamp: Date(), timeZone: "Europe/Paris")]
        #expect(WatchMessage.stamps(in: try WatchMessage.pack(s)) == s)
        let r = StampReceipt(saved: ["a"], failed: ["b"])
        #expect(WatchMessage.receipt(in: try WatchMessage.pack(r)) == r)
        let status = WatchStatus(tracking: .paused, asOf: t0)
        #expect(WatchMessage.status(in: try WatchMessage.pack(status)) == status)
        #expect(WatchMessage.stamps(in: try WatchMessage.pack(r)) == nil)
        #expect(WatchMessage.stamps(in: ["stamps": Data("{}".utf8)]) == nil)
        // WatchConnectivity only carries property-list values
        #expect(PropertyListSerialization.propertyList(try WatchMessage.pack(s), isValidFor: .binary))
    }

    /// The end-to-end contract: receipts lost, batches repeated, one stamp each in the diary.
    @Test func lostReceiptsNeverDuplicate() throws {
        let store = try TravelStore.inMemory(), edit = EditService(store: store)
        var box = StampOutbox()
        let taps = (0..<3).map { t0.addingTimeInterval(Double($0) * 300) }
        for t in taps {
            _ = box.tap(at: t)
            for s in box.unsynced { _ = try edit.receiveWatchStamp(id: s.id, at: s.timestamp, timeZone: s.timeZone, receivedAt: t) }
        }
        #expect(box.unsynced.count == 3)        // no receipt got through
        #expect(try store.stamps(from: .distantPast, to: .distantFuture).map(\.timestamp) == taps)
    }

    @Test func statusCasesMatchTheWidgets() {
        for c in WatchStatus.Tracking.allCases { #expect(WidgetSnapshot.Tracking(rawValue: c.rawValue) != nil) }
        for c: WidgetSnapshot.Tracking in [.recording, .paused, .permissionNeeded, .backgroundLimited] {
            #expect(WatchStatus.Tracking(rawValue: c.rawValue) != nil)
        }
    }
}
