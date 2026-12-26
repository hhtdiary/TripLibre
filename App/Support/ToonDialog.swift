import SwiftUI
import HHTCore

// The app's own dialog (issue #139): a sticker card that springs up from the bottom, in place of the system's alerts
// and confirmation dialogs. One look for confirming, naming, finishing and failing: `.toonDialog(...)`.

/// The button that does what the dialog asks about. Its action runs once the card has gone, so it may close the
/// screen under it or open another dialog.
struct ToonDialogAction {
    var title: String
    var fill: Color = Toon.accent
    /// For what can't be brought back: the button has to be held down, not tapped.
    var hold = false
    var disabled = false
    var perform: () -> Void
}

extension View {
    /// `cancel` is the way out: also a tap outside the card, a pull down and VoiceOver's escape gesture.
    func toonDialog(_ title: String, isPresented: Binding<Bool>, symbol: String, color: Color = Toon.accent, message: String? = nil,
                    action: ToonDialogAction? = nil, cancel: String = L("Cancel"), join: ToonJoin? = nil) -> some View {
        toonDialog(title, isPresented: isPresented, symbol: symbol, color: color, message: message, action: action, cancel: cancel, join: join) { EmptyView() }
    }

    func toonDialog<Extra: View>(_ title: String, isPresented: Binding<Bool>, symbol: String, color: Color = Toon.accent, message: String? = nil,
                                 action: ToonDialogAction? = nil, cancel: String = L("Cancel"), join: ToonJoin? = nil,
                                 @ViewBuilder extra: @escaping () -> Extra) -> some View {
        modifier(ToonDialogPresenter(isPresented: isPresented) { close in
            ToonDialog(title: title, symbol: symbol, color: color, message: message, action: action, cancel: cancel, join: join,
                       extra: extra(), close: close)
        })
    }
}

/// Puts the card in a clear full-screen cover, so it lies over sheets and the tab bar and is modal to VoiceOver. The
/// cover itself appears at once; the card brings its own motion.
private struct ToonDialogPresenter<Card: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder let card: (_ close: @escaping ((() -> Void)?) -> Void) -> Card
    @State private var covered = false
    @State private var pending: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, on in cover(on) }
            .fullScreenCover(isPresented: $covered, onDismiss: finish) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                card { action in
                    pending = action
                    cover(false)
                }
                .presentationBackground(.clear)
            }
    }

    private func cover(_ on: Bool) {
        guard covered != on else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { covered = on }
    }

    private func finish() {
        let action = pending
        pending = nil
        isPresented = false
        action?()
    }
}

private struct ToonDialog<Extra: View>: View {
    let title: String
    let symbol: String
    let color: Color
    let message: String?
    let action: ToonDialogAction?
    let cancel: String
    let join: ToonJoin?
    let extra: Extra
    /// Takes the cover away, then runs the action given.
    let close: ((() -> Void)?) -> Void

    @State private var shown = false
    @State private var leaving = false
    @State private var joined = false
    @State private var pull: CGFloat = 0
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far the icon sticks out above the card.
    private static var overhang: CGFloat { 28 }

    var body: some View {
        GeometryReader { screen in
            ZStack(alignment: .bottom) {
                Toon.ink.opacity(shown ? 0.42 : 0)
                    .ignoresSafeArea()
                    .onTapGesture { leave() } // a11y-check:disable tap-gesture-missing-button-trait (hidden from VoiceOver, which has the Cancel button and the escape gesture)
                    .accessibilityHidden(true)
                ScrollView {
                    card.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .scrollDisabled(height <= screen.size.height)
                .scrollClipDisabled()
                .frame(height: height == 0 ? nil : min(height, screen.size.height))
                .offset(y: offset(screen.size.height + screen.safeAreaInsets.bottom))
                .opacity(reduceMotion && !shown ? 0 : 1)
                .gesture(dragDown, including: height <= screen.size.height ? .all : .subviews)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear { withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.22)) { shown = true } }
        .accessibilityAction(.escape) { leave() }
        .sensoryFeedback(.warning, trigger: shown) { _, on in on && action?.hold == true }
    }

    private func offset(_ travel: CGFloat) -> CGFloat {
        if reduceMotion { return 0 }
        return shown ? pull : travel
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.toon(22, .black)).foregroundStyle(Toon.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message).font(.toon(15, .medium)).foregroundStyle(Toon.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let join { ToonJoinStrip(join: join, joined: joined) }
            extra
            buttons
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 40).padding(.bottom, 22)
        .toonCard(radius: 30, shadow: 4)
        .overlay(alignment: .topLeading) {
            ToonChip(symbol: symbol, color: color, size: 56)
                .rotationEffect(.degrees(shown || reduceMotion ? -5 : -24))
                .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.45).delay(0.1), value: shown)
                .offset(x: 20, y: -Self.overhang)
        }
        .padding(.top, Self.overhang + 6)
        .padding(.leading, 14).padding(.trailing, 18).padding(.bottom, 12)
    }

    @ViewBuilder private var buttons: some View {
        if let action, !action.hold {
            HalvesOrStack(spacing: 12) { confirmButton(action); cancelButton }
        } else {
            VStack(spacing: 12) {
                if let action { ToonHoldButton(title: action.title, fill: action.fill) { confirm(action) } }
                cancelButton
            }
        }
    }

    private var cancelButton: some View {
        Button { leave() } label: { Text(cancel).frame(maxWidth: .infinity) }
            .buttonStyle(ToonButtonStyle(height: 48, fontSize: 16, shadow: 3))
            .accessibilityIdentifier("dialogCancel")
    }

    private func confirmButton(_ action: ToonDialogAction) -> some View {
        Button { confirm(action) } label: { Text(action.title).frame(maxWidth: .infinity) }
            .buttonStyle(ToonButtonStyle(fill: action.disabled ? Toon.stone : action.fill, height: 48, fontSize: 16, shadow: 3))
            .disabled(action.disabled)
            .accessibilityIdentifier("dialogConfirm")
    }

    /// Pulling the card down puts it away; pulling up gives a little.
    private var dragDown: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { g in if !leaving { pull = g.translation.height > 0 ? g.translation.height : g.translation.height / 8 } }
            .onEnded { g in
                if g.translation.height > 90 || g.predictedEndTranslation.height > 220 { leave() } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.25)) { pull = 0 }
                }
            }
    }

    private func confirm(_ action: ToonDialogAction) {
        guard !leaving else { return }
        guard join != nil, !reduceMotion else { leave(then: action.perform); return }
        leaving = true
        withAnimation(.spring(duration: 0.4)) { joined = true } completion: { slideAway(then: action.perform) }
    }

    private func leave(then action: (() -> Void)? = nil) {
        guard !leaving else { return }
        leaving = true
        slideAway(then: action)
    }

    private func slideAway(then action: (() -> Void)?) {
        withAnimation(reduceMotion ? .easeIn(duration: 0.15) : .easeIn(duration: 0.22)) { shown = false } completion: { close(action) }
    }
}

/// Two buttons in equal halves, the first one trailing, when each fits its half untruncated; else stacked, the first
/// one on top. (`ViewThatFits` would compare their total width and cut the longer title short.)
private struct HalvesOrStack: Layout {
    var spacing: CGFloat

    private func half(_ width: CGFloat) -> CGFloat { (width - spacing) / 2 }

    private func fits(_ subviews: Subviews, _ width: CGFloat) -> Bool {
        subviews.allSatisfy { $0.sizeThatFits(.unspecified).width <= half(width) }
    }

    private func height(_ view: LayoutSubview, _ width: CGFloat) -> CGFloat {
        view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        if fits(subviews, width) { return CGSize(width: width, height: subviews.map { height($0, half(width)) }.max() ?? 0) }
        return CGSize(width: width, height: subviews.map { height($0, width) }.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let side = fits(subviews, bounds.width)
        let width = side ? half(bounds.width) : bounds.width
        var y = bounds.minY
        for (i, view) in subviews.enumerated() {
            let x = side && i == 0 ? bounds.maxX - width : bounds.minX
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: side ? bounds.height : nil))
            if !side { y += height(view, width) + spacing }
        }
    }
}

// MARK: - Hold to confirm

/// Fills up while it is held and acts when full. VoiceOver, Switch Control and Voice Control can't hold a button, so
/// for them it asks once more instead: the first activation changes the title, the second one acts.
private struct ToonHoldButton: View {
    let title: String
    let fill: Color
    let action: () -> Void
    @State private var filled = false
    @State private var armed = false
    @State private var done = false
    @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 50

    private static let seconds = 1.5

    var body: some View {
        Text(armed ? L("Really erase?") : title)
            .font(.toon(16)).foregroundStyle(Toon.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(alignment: .leading) {
                GeometryReader { g in fill.frame(width: filled ? g.size.width : 0) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .toonCard(radius: 24, shadow: filled ? 0 : 3)
            .offset(x: filled ? 3 : 0, y: filled ? 3 : 0)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: Self.seconds, maximumDistance: 60) { finish() } onPressingChanged: { down in
                guard !done else { return }
                withAnimation(down ? .linear(duration: Self.seconds) : .easeOut(duration: 0.2)) { filled = down }
            }
            .sensoryFeedback(.success, trigger: done)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if armed { finish() } else { armed = true } }
            .accessibilityIdentifier("dialogConfirm")
    }

    private func finish() {
        guard !done else { return }
        done = true
        filled = true
        action()
    }
}

// MARK: - What a removal joins

/// Two stretches of the day and what lies between them: taking the middle out makes one.
struct ToonJoin {
    struct Part {
        var symbol: String
        var color: Color
        var name: String
        var duration: TimeInterval
    }

    var before: Part
    var middle: Part
    var after: Part
    var start: Date
    /// Nil while the last stretch is still going on.
    var end: Date?

    private var total: TimeInterval { before.duration + middle.duration + after.duration }
    /// The joined stretch keeps an icon and colour only when both sides agree: otherwise the app works the mode out.
    var joined: Part {
        let same = before.symbol == after.symbol
        return Part(symbol: same ? before.symbol : "arrow.triangle.merge", color: same ? before.color : Toon.sun,
                    name: same ? before.name : "", duration: total)
    }

    /// Taking out a stop joins the trips on both sides of it. Nil at the edge of the data, where there is only one.
    static func removing(_ v: Visit, in store: TravelStore) -> ToonJoin? {
        guard let left = v.departure, let trips = try? store.tripsReferencing(visitID: v.id),
              let a = trips.first(where: { $0.destinationVisitID == v.id }), let b = trips.first(where: { $0.originVisitID == v.id }) else { return nil }
        func part(_ t: Trip) -> Part { Part(symbol: t.mode.symbol, color: t.mode.color, name: t.mode.localizedLabel, duration: t.duration) }
        return ToonJoin(before: part(a), middle: Part(symbol: "mappin", color: Toon.stone, name: L("Visit"), duration: left.timeIntervalSince(v.arrival)),
                        after: part(b), start: a.departure, end: b.arrival)
    }

    /// Taking out a trip joins the stays on both sides of it.
    static func removing(_ t: Trip, from a: Visit?, to b: Visit?) -> ToonJoin? {
        guard let a, let b else { return nil }
        func part(_ v: Visit) -> Part { Part(symbol: "mappin", color: Toon.sun, name: L("Visit"), duration: v.duration()) }
        return ToonJoin(before: part(a), middle: Part(symbol: t.mode.symbol, color: Toon.stone, name: t.mode.localizedLabel, duration: t.duration),
                        after: part(b), start: a.arrival, end: b.departure)
    }
}

/// The three stretches as one bar; confirming closes the middle one up.
private struct ToonJoinStrip: View {
    let join: ToonJoin
    let joined: Bool
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 38
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if typeSize.isAccessibilitySize { stacked } else { bar.frame(height: height) }
            }
            .overlay {
                label(join.joined).frame(maxWidth: .infinity, maxHeight: .infinity).background(join.joined.color).opacity(joined ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Toon.ink, lineWidth: Toon.line))
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(Fmt.time(join.start)) – \(until)")
                        result
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 6) {
                        Text(Fmt.time(join.start))
                        Spacer(minLength: 0)
                        result
                        Spacer(minLength: 0)
                        Text(until)
                    }
                }
            }
            .font(.toon(12, .bold)).monospacedDigit().foregroundStyle(Toon.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("%@, %@ and %@ become one: %@", spoken(join.before), spoken(join.middle), spoken(join.after), spoken(join.joined)))
        .accessibilityIdentifier("dialogJoin")
    }

    private var until: String { join.end.map { Fmt.time($0) } ?? L("now") }

    private var result: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.forward").accessibilityHidden(true)
            Text(verbatim: [join.joined.name, Fmt.duration(join.joined.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    private var bar: some View {
        GeometryReader { g in
            let w = widths(g.size.width)
            HStack(spacing: 0) {
                segment(join.before, width: w.0)
                segment(join.middle, width: w.1)
                    .overlay { HStack { edge; Spacer(minLength: 0); edge }.opacity(joined ? 0 : 1) }
                segment(join.after, width: w.2)
            }
        }
    }

    /// One under the other at accessibility text sizes, where three side by side would have to shrink.
    private var stacked: some View {
        VStack(spacing: 0) {
            ForEach(Array([join.before, join.middle, join.after].enumerated()), id: \.offset) { _, p in
                label(p).padding(.vertical, 6).frame(maxWidth: .infinity).background(p.color)
            }
        }
    }

    private func spoken(_ p: ToonJoin.Part) -> String { [p.name, Fmt.duration(p.duration)].filter { !$0.isEmpty }.joined(separator: " ") }

    /// In proportion to time, but each wide enough to read.
    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let least = total * 0.26
        let spare = total - least * 3
        let a = max(join.before.duration, 0), m = max(join.middle.duration, 0), b = max(join.after.duration, 0)
        let sum = max(a + m + b, 1)
        let middle = joined ? 0 : least + spare * m / sum
        let sides = total - middle
        let first = joined ? sides / 2 : least + spare * a / sum
        return (first, middle, sides - first)
    }

    private var edge: some View { Toon.ink.frame(width: Toon.line) }

    private func segment(_ p: ToonJoin.Part, width: CGFloat) -> some View {
        label(p).opacity(joined ? 0 : 1).frame(width: max(width, 0)).frame(maxHeight: .infinity).background(p.color).clipped()
    }

    private func label(_ p: ToonJoin.Part) -> some View {
        HStack(spacing: 4) {
            Image(systemName: p.symbol).accessibilityHidden(true)
            Text(Fmt.duration(p.duration)).monospacedDigit()
        }
        .font(.toon(13, .heavy)).foregroundStyle(Toon.ink)
        .lineLimit(1).minimumScaleFactor(0.5) // a11y-check:disable line-limit-1 (the strip repeats, for the eye, what its label and the message say)
        .padding(.horizontal, 6)
    }
}

// MARK: - Text field

/// The dialog's one text field, with the keyboard up from the start.
struct ToonDialogField: View {
    let label: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.toon(13)).foregroundStyle(Toon.muted).accessibilityHidden(true)
            TextField(label, text: $text)
                .font(.toon(17, .bold)).foregroundStyle(Toon.ink)
                .submitLabel(.done)
                .focused($focused)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .toonCard(Toon.cream, radius: 16, shadow: 0)
                .accessibilityLabel(label)
                .accessibilityIdentifier("dialogField")
        }
        .onAppear { focused = true }
    }
}
