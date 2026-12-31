import SwiftUI

/// TripLibre on the Apple Watch (issue #98): one button that stamps a stop, and what became of the stamp. It has no
/// location, motion, database or inference; the iPhone app does all of that.
@main
struct WatchApp: App {
    @StateObject private var link = PhoneLink.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            StampView().environmentObject(link)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { link.sendUnsynced() }
        }
        // the system woke the app to deliver something from the iPhone, usually a receipt
        .backgroundTask(.watchConnectivity) { await PhoneLink.shared.receivePending() }
    }
}
