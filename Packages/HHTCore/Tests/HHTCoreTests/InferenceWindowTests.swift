import Foundation
import Testing
@testable import HHTCore

/// Inference must stay proportional to the new data, not to the length of the diary.
@Suite("Inference window")
struct InferenceWindowTests {
    private static let hour: TimeInterval = 3600

    /// Home, then a stop at the grocery deleted while the user was still there, then `laterDays` of commuting.
    private func diary(laterDays: Int) throws -> (store: TravelStore, engine: InferenceEngine, deleted: Visit, end: Date) {
        var t = Trajectory(start: Trajectory.date("2026-10-01 08:00"), at: Philly.home)
        t.stay(minutes: 60)
        t.move(to: Philly.grocery, speed: 1.3, activity: .walking)
        t.stay(minutes: 30)
        let store = try makeStore(t)
        let engine = InferenceEngine(store: store)
        try engine.processNew(now: t.t)
        let open = try #require(try store.latestVisit())
        #expect(open.departure == nil)
        try EditService(store: store).deleteVisit(open.id)

        t.points = []; t.motion = []
        t.stay(minutes: 30)
        for _ in 0..<laterDays {
            t.move(to: Philly.penn, speed: 1.3, activity: .walking)
            t.stay(minutes: 8 * 60)
            t.move(to: Philly.home, speed: 1.3, activity: .walking)
            t.stay(minutes: 14 * 60)
        }
        try store.insertPoints(t.points)
        try store.insertMotion(t.motion)
        try engine.processNew(now: t.t)
        return (store, engine, try #require(try store.visit(open.id)), t.t)
    }

    @Test func stopDeletedWhileOpenDoesNotPullLaterRunsBack() throws {
        let d = try diary(laterDays: 5)
        #expect(d.deleted.deleted && d.deleted.departure == nil)
        let latest = try #require(try d.store.latestVisit())
        #expect(try d.engine.processNew(now: d.end).windowStart == latest.arrival)
        // a range in the past is not stretched either, at its start or its end
        let from = d.deleted.arrival.addingTimeInterval(60 * Self.hour), to = from.addingTimeInterval(Self.hour)
        let r = try d.engine.process(from: from, to: to, now: d.end)
        #expect(r.windowStart > d.deleted.arrival.addingTimeInterval(24 * Self.hour))
        #expect(r.windowEnd < d.end.addingTimeInterval(-24 * Self.hour))
    }

    @Test func rebuildingFromInsideTheDeletedStopDoesNotBringItBack() throws {
        let d = try diary(laterDays: 2)
        let before = try d.store.allVisits().map(\.arrival)
        let r = try d.engine.process(from: d.deleted.arrival.addingTimeInterval(15 * 60), to: d.end, now: d.end)
        #expect(r.windowStart == d.deleted.arrival)
        #expect(try d.store.allVisits().map(\.arrival) == before)
    }

    /// The full scans that the binary search replaced, kept as the oracle.
    @Test func motionLookupsMatchAFullScan() {
        let moving: Set<MotionSample.Activity> = [.walking, .running, .cycling, .automotive]
        let kinds: [MotionSample.Activity] = [.walking, .running, .cycling, .automotive, .stationary, .unknown]
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        var rng = SplitMix(seed: 7)
        for round in 0..<300 {
            var samples: [MotionSample] = []
            for _ in 0..<(round % 40) {
                // whole minutes, so equal timestamps and samples exactly on a bound occur
                samples.append(MotionSample(timestamp: t0.addingTimeInterval(Double(rng.next() % 120) * 60),
                                            activity: kinds[Int(rng.next() % 6)], confidence: Int(rng.next() % 3)))
            }
            let timeline = MotionTimeline(samples)
            let from = t0.addingTimeInterval(Double(rng.next() % 140) * 60 - 600)
            let to = from.addingTimeInterval(Double(rng.next() % 90) * 60)

            var seconds: [MotionSample.Activity: TimeInterval] = [:]
            var bouts: [(start: Date, end: Date)] = []
            let all = timeline.samples
            for (i, s) in all.enumerated() where s.confidence >= 1 {
                let start = max(s.timestamp, from), end = min(i + 1 < all.count ? all[i + 1].timestamp : to, to)
                guard end > start else { continue }
                seconds[s.activity, default: 0] += end.timeIntervalSince(start)
                guard moving.contains(s.activity) else { continue }
                if let last = bouts.last, start.timeIntervalSince(last.end) <= 180 {
                    bouts[bouts.count - 1].end = max(last.end, end)
                } else {
                    bouts.append((start, end))
                }
            }
            #expect(timeline.seconds(from: from, to: to) == seconds)
            let got = timeline.movementBouts(from: from, to: to)
            #expect(got.map(\.start) == bouts.map(\.start) && got.map(\.end) == bouts.map(\.end))
        }
    }
}
