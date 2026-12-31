#if os(iOS)
import Foundation
import HHTCore
import WatchConnectivity
import WatchLink

/// The iPhone's end of the Apple Watch app (issue #98): takes in the stamps made there, answers once they are in the
/// database, and tells the watch the tracking status. It reads and writes nothing itself; `AppModel` does.
///
/// iOS launches the app in the background to deliver a message, so the session is activated at every launch.
@MainActor
final class WatchBridge: NSObject {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Leaves the newest status for the watch; the system delivers only the latest, when it suits.
    func publish(_ snapshot: WidgetSnapshot) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let tracking = WatchStatus.Tracking(rawValue: snapshot.tracking.rawValue) else { return }
        do {
            try session.updateApplicationContext(WatchMessage.pack(WatchStatus(tracking: tracking, asOf: snapshot.generatedAt)))
        } catch {
            NSLog("HHT: watch status failed \(error)")
        }
    }

    /// Nothing is answered for a payload this version can't read, so the watch keeps its stamps.
    private func receive(_ message: [String: Any], receivedAt: Date, answer: @escaping ([String: Any]) -> Void) {
        guard let model, let stamps = WatchMessage.stamps(in: message) else { return answer([:]) }
        model.receiveWatchStamps(stamps, receivedAt: receivedAt) { receipt in
            var reply = (try? WatchMessage.pack(receipt)) ?? [:]
            // the watch is listening anyway, so it also learns the tracking status as of now
            if let tracking = WatchStatus.Tracking(rawValue: model.widgets.tracking(model.collector).rawValue),
               let status = try? WatchMessage.pack(WatchStatus(tracking: tracking, asOf: Date())) {
                reply.merge(status) { old, _ in old }
            }
            answer(reply)
        }
    }
}

// WatchConnectivity calls its delegate on a background queue.
extension WatchBridge: WCSessionDelegate {
    /// The watch is reachable and waits for the answer.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let now = Date()
        DispatchQueue.main.async { self.receive(message, receivedAt: now, answer: replyHandler) }
    }

    /// Queued by the system while the two were apart: the receipt goes back the same way.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let now = Date()
        DispatchQueue.main.async {
            self.receive(userInfo, receivedAt: now) { answer in
                if !answer.isEmpty { WCSession.default.transferUserInfo(answer) }
            }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { NSLog("HHT: watch session failed \(error)") }
        DispatchQueue.main.async { self.model?.widgets.schedule() }     // also publishes the watch's status
    }

    /// The watch app was installed, or another watch paired.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.model?.widgets.schedule() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another watch: connect to that one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}
#endif
