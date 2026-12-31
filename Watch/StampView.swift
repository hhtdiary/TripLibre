import SwiftUI
import WatchLink

/// The whole app: the stamp button, the last stamp's state, and the iPhone's last known tracking status.
struct StampView: View {
    @EnvironmentObject private var link: PhoneLink
    @State private var saved = 0
    @State private var failed = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                stampButton
                stampState
                TrackingStatusView(status: link.status)
            }
            .padding(.horizontal, 4)
        }
        .sensoryFeedback(.success, trigger: saved)
        .sensoryFeedback(.error, trigger: failed)
    }

    private var stampButton: some View {
        Button {
            let now = Date()        // the tap itself, before anything else
            if link.stamp(at: now) { saved += 1 } else { failed += 1 }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "hand.tap.fill").font(.title).accessibilityHidden(true)
                Text("Stamp this moment").font(.system(.headline, design: .rounded, weight: .heavy))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(WatchStyle.ink)
            .frame(maxWidth: .infinity, minHeight: 92)
            .padding(.horizontal, 8)
            .background(WatchStyle.sun, in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Records that you stopped somewhere around here, around now")
        .primaryHandGesture()
    }

    @ViewBuilder private var stampState: some View {
        if link.saveFailed {
            Label("Couldn't save the stamp", systemImage: "exclamationmark.triangle.fill").foregroundStyle(WatchStyle.coral)
                .font(.footnote.weight(.bold))
        } else if let last = link.outbox.latest {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: symbol(last.state)).foregroundStyle(color(last.state)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text(last.state))
                        Text(last.stamp.timestamp, format: WatchStyle.when(last.stamp.timestamp)).foregroundStyle(.secondary)
                    }
                }
                .font(.footnote.weight(.bold))
                .accessibilityElement(children: .combine)
                if link.outbox.unsynced.count > 1 {
                    Text("Waiting to sync: \(link.outbox.unsynced.count)").font(.caption2).foregroundStyle(.secondary)
                }
                if link.outbox.hasFailures {
                    Button("Try again") { link.sendUnsynced() }.font(.footnote.weight(.bold))
                }
            }
        }
    }

    private func text(_ s: StampOutbox.State) -> LocalizedStringKey {
        switch s {
        case .saved: return "Saved on Watch"
        case .failed: return "Not synced, still on Watch"
        case .synced: return "Synced to iPhone"
        }
    }

    private func symbol(_ s: StampOutbox.State) -> String {
        switch s {
        case .saved: return "applewatch"
        case .failed: return "exclamationmark.triangle.fill"
        case .synced: return "checkmark.circle.fill"
        }
    }

    private func color(_ s: StampOutbox.State) -> Color {
        switch s {
        case .saved: return WatchStyle.sun
        case .failed: return WatchStyle.coral
        case .synced: return WatchStyle.lime
        }
    }
}

/// Tracking on the iPhone, always with when the iPhone said so: the watch can't know what is true right now.
struct TrackingStatusView: View {
    let status: WatchStatus?

    var body: some View {
        VStack(spacing: 1) {
            if let status {
                Text(text(status.tracking)).font(.caption2.weight(.bold))
                Text("iPhone, as of \(status.asOf.formatted(WatchStyle.when(status.asOf)))").font(.caption2)
            } else {
                Text("No status from iPhone yet").font(.caption2)
            }
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private func text(_ t: WatchStatus.Tracking) -> LocalizedStringKey {
        switch t {
        case .recording: return "Tracking on"
        case .paused: return "Tracking paused"
        case .permissionNeeded: return "Tracking needs location access"
        case .backgroundLimited: return "Tracking only while the app is open"
        }
    }
}

enum WatchStyle {
    // the app's sticker colours (App/Support/Theme.swift)
    static let ink = Color(red: 0x22 / 255, green: 0x19 / 255, blue: 0x3A / 255)
    static let sun = Color(red: 1, green: 0xC9 / 255, blue: 0x3C / 255)
    static let lime = Color(red: 0x8B / 255, green: 0xDB / 255, blue: 0x5E / 255)
    static let coral = Color(red: 1, green: 0x8A / 255, blue: 0x6E / 255)

    /// The time, with the date unless it was today.
    static func when(_ date: Date) -> Date.FormatStyle {
        let time = Date.FormatStyle.dateTime.hour().minute()
        return Calendar.current.isDateInToday(date) ? time : time.month(.abbreviated).day()
    }
}

private extension View {
    /// Double Tap (pinching finger and thumb) presses this button, on watches that have it.
    @ViewBuilder func primaryHandGesture() -> some View {
        if #available(watchOS 11.0, *) { handGestureShortcut(.primaryAction) } else { self }
    }
}
