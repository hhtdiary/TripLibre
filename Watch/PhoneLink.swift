import Foundation
import WatchConnectivity
import WatchLink

/// The watch's end of the link to the iPhone app: keeps the stamps on disk and sends them until the iPhone confirms.
///
/// With the iPhone in reach a stamp goes as a message, answered as soon as it is saved there. Otherwise the system
/// queues it (`transferUserInfo`) and delivers it later, even if this app has quit. Sending the same stamp both ways,
/// or twice, is harmless: the iPhone knows it by its ID.
@MainActor
final class PhoneLink: NSObject, ObservableObject {
    static let shared = PhoneLink()

    @Published private(set) var outbox: StampOutbox
    /// What the iPhone last said about tracking; nil until it has.
    @Published private(set) var status: WatchStatus?
    /// The last tap could not be written to the watch's storage, so there is no stamp.
    @Published private(set) var saveFailed = false

    private let file = URL.applicationSupportDirectory.appending(path: "stamps.json")
    /// IDs in a message that hasn't been answered yet.
    private var inFlight: Set<String> = []

    override private init() {
        outbox = StampOutbox.read(from: file)
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Returns whether the watch now holds this stamp (a new one, or the one a double tap repeats).
    @discardableResult
    func stamp(at time: Date) -> Bool {
        var box = outbox
        if box.tap(at: time).isNew {
            // on disk before the screen says so
            do { try box.write(to: file) } catch {
                NSLog("HHT Watch: couldn't save a stamp: \(error)")
                saveFailed = true
                return false
            }
            outbox = box
        }
        saveFailed = false
        sendUnsynced()
        return true
    }

    /// Send everything the iPhone hasn't confirmed. Called after a tap, when the app opens, when the iPhone comes in
    /// reach and by Try again.
    func sendUnsynced() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }     // activation calls this again
        let stamps = outbox.unsynced.filter { !inFlight.contains($0.id) }
        guard !stamps.isEmpty, let message = try? WatchMessage.pack(stamps) else { return }
        if outbox.hasFailures { update { $0.retrying() } }
        guard session.isReachable else { return queue(stamps) }
        let ids = stamps.map(\.id)
        inFlight.formUnion(ids)
        session.sendMessage(message, replyHandler: { reply in
            let receipt = WatchMessage.receipt(in: reply)
            DispatchQueue.main.async {
                self.inFlight.subtract(ids)
                self.readStatus(in: reply)
                // an answer without a receipt: an iPhone app that doesn't understand this one yet
                self.update { if let receipt { $0.apply(receipt) } else { $0.deliveryFailed(ids) } }
            }
        }, errorHandler: { error in
            NSLog("HHT Watch: message failed, queueing: \(error)")
            DispatchQueue.main.async {
                self.inFlight.subtract(ids)
                self.queue(stamps)
            }
        })
    }

    /// Hand stamps to the system's own queue, unless they are already in it.
    private func queue(_ stamps: [WatchStamp]) {
        let session = WCSession.default
        let queued = Set(session.outstandingUserInfoTransfers.flatMap { WatchMessage.stamps(in: $0.userInfo) ?? [] }.map(\.id))
        let new = stamps.filter { !queued.contains($0.id) }
        guard !new.isEmpty, let message = try? WatchMessage.pack(new) else { return }
        session.transferUserInfo(message)
    }

    private func update(_ change: (inout StampOutbox) -> Void) {
        var box = outbox
        change(&box)
        guard box != outbox else { return }
        outbox = box
        // if this write fails the file still lists the stamps as unsynced, so at worst they are sent once more
        do { try box.write(to: file) } catch { NSLog("HHT Watch: couldn't update the stamps file: \(error)") }
    }

    /// Statuses come with receipts and as the application context, in no fixed order: keep the newest.
    private func readStatus(in message: [String: Any]) {
        if let s = WatchMessage.status(in: message), s.asOf > status?.asOf ?? .distantPast { status = s }
    }

    /// Stay awake until the system has handed over what it woke us for (it ends the task itself if that takes long).
    func receivePending() async {
        while !Task.isCancelled, WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

// WatchConnectivity calls its delegate on a background queue.
extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { NSLog("HHT Watch: session failed \(error)") }
        DispatchQueue.main.async {
            self.readStatus(in: WCSession.default.receivedApplicationContext)
            self.sendUnsynced()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async { if WCSession.default.isReachable { self.sendUnsynced() } }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        DispatchQueue.main.async { self.readStatus(in: context) }
    }

    /// The receipt for stamps that went through the system's queue.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let receipt = WatchMessage.receipt(in: userInfo) else { return }
        DispatchQueue.main.async {
            self.readStatus(in: userInfo)
            self.update { $0.apply(receipt) }
        }
    }

    /// Delivered is not saved: only a receipt marks stamps as synced. A transfer the system gave up on is a failure.
    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let error, let stamps = WatchMessage.stamps(in: transfer.userInfo) else { return }
        NSLog("HHT Watch: transfer failed \(error)")
        DispatchQueue.main.async { self.update { $0.deliveryFailed(stamps.map(\.id)) } }
    }
}
