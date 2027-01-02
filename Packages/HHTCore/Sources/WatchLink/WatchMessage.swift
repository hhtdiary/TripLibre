import Foundation

/// A tap on the watch: when, and which event it is. No location; the iPhone adds a coarse one if it can (issue #98).
public struct WatchStamp: Codable, Equatable, Identifiable, Sendable {
    /// Lowercase UUID, made on the watch. It becomes the stamp's ID on the iPhone, so a resend is the same stamp.
    public var id: String
    /// The moment of the tap, not of delivery.
    public var timestamp: Date
    /// The watch's time zone at the tap (IANA identifier).
    public var timeZone: String

    public init(id: String = UUID().uuidString.lowercased(), timestamp: Date, timeZone: String = TimeZone.current.identifier) {
        self.id = id; self.timestamp = timestamp; self.timeZone = timeZone
    }
}

/// The iPhone's answer to a batch of stamps, sent only after its database has committed (or refused) them.
public struct StampReceipt: Codable, Equatable, Sendable {
    /// In the iPhone's diary: saved now, or by an earlier delivery.
    public var saved: [String]
    /// The iPhone got them but couldn't save them; the watch keeps them and tries again.
    public var failed: [String]

    public init(saved: [String] = [], failed: [String] = []) { self.saved = saved; self.failed = failed }
}

/// Tracking status as the iPhone last reported it. A snapshot, never live: always show `asOf` with it.
public struct WatchStatus: Codable, Equatable, Sendable {
    /// Same cases as HHTCore's `WidgetSnapshot.Tracking` (checked by a test).
    public enum Tracking: String, Codable, CaseIterable, Sendable {
        case recording, paused, permissionNeeded, backgroundLimited
    }

    public var tracking: Tracking
    public var asOf: Date

    public init(tracking: Tracking, asOf: Date) { self.tracking = tracking; self.asOf = asOf }
}

/// The WatchConnectivity dictionaries: one key per kind of payload, holding its JSON. A payload an app version
/// doesn't know or can't read decodes to nil, so it is never acknowledged and the watch keeps its stamps.
public enum WatchMessage {
    private static let stampsKey = "stamps", receiptKey = "receipt", statusKey = "status"

    public static func pack(_ stamps: [WatchStamp]) throws -> [String: Any] { [stampsKey: try JSONEncoder().encode(stamps)] }
    public static func pack(_ receipt: StampReceipt) throws -> [String: Any] { [receiptKey: try JSONEncoder().encode(receipt)] }
    public static func pack(_ status: WatchStatus) throws -> [String: Any] { [statusKey: try JSONEncoder().encode(status)] }

    public static func stamps(in message: [String: Any]) -> [WatchStamp]? { unpack(message, stampsKey) }
    public static func receipt(in message: [String: Any]) -> StampReceipt? { unpack(message, receiptKey) }
    public static func status(in message: [String: Any]) -> WatchStatus? { unpack(message, statusKey) }

    private static func unpack<T: Decodable>(_ message: [String: Any], _ key: String) -> T? {
        (message[key] as? Data).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
