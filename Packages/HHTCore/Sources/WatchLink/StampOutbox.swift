import Foundation

/// The watch's durable list of stamps (issue #98). A stamp is written to disk before the watch calls it saved, and
/// stays until the iPhone's receipt says its diary has it; only then does it count as synced.
public struct StampOutbox: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// On the watch, waiting for the iPhone.
        case saved
        /// The last delivery failed. Still on the watch, and sent again at the next chance.
        case failed
        /// The iPhone confirmed it is in the diary.
        case synced
    }

    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var stamp: WatchStamp
        public var state: State
        public var id: String { stamp.id }
    }

    /// A second tap this soon is the same stamp, like the iPhone's button (`EditService.stampRepeatWindow`).
    public static let repeatWindow: TimeInterval = 30

    /// Oldest first: everything the iPhone hasn't confirmed, plus the newest one it has, to show and to catch repeats.
    public private(set) var entries: [Entry] = []

    public init() {}

    public var latest: Entry? { entries.last }
    public var unsynced: [WatchStamp] { entries.filter { $0.state != .synced }.map(\.stamp) }
    public var hasFailures: Bool { entries.contains { $0.state == .failed } }

    /// Record a tap, or return the stamp it repeats.
    public mutating func tap(at time: Date, timeZone: String = TimeZone.current.identifier) -> (stamp: WatchStamp, isNew: Bool) {
        if let last = latest?.stamp, (0...Self.repeatWindow).contains(time.timeIntervalSince(last.timestamp)) {
            return (last, false)
        }
        let s = WatchStamp(timestamp: time, timeZone: timeZone)
        entries.append(Entry(stamp: s, state: .saved))
        prune()
        return (s, true)
    }

    public mutating func apply(_ receipt: StampReceipt) {
        mark(receipt.failed, .failed)
        mark(receipt.saved, .synced)
        prune()
    }

    /// The system gave up delivering these.
    public mutating func deliveryFailed(_ ids: [String]) { mark(ids, .failed) }

    /// About to be sent again.
    public mutating func retrying() {
        for i in entries.indices where entries[i].state == .failed { entries[i].state = .saved }
    }

    private mutating func mark(_ ids: [String], _ state: State) {
        // a late failure never undoes a confirmation: resends can overlap
        for i in entries.indices where entries[i].state != .synced && ids.contains(entries[i].id) { entries[i].state = state }
    }

    /// The watch keeps no history: a confirmed stamp goes once a newer stamp takes its place on screen.
    private mutating func prune() {
        let latestID = latest?.id
        entries.removeAll { $0.state == .synced && $0.id != latestID }
    }

    // MARK: - File

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Empty when there is no file yet. An unreadable file is set aside, not overwritten: it may hold unsent stamps.
    public static func read(from url: URL) -> StampOutbox {
        guard let data = try? Data(contentsOf: url) else { return StampOutbox() }
        if let box = try? JSONDecoder().decode(StampOutbox.self, from: data) { return box }
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return StampOutbox()
    }
}
