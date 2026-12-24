import SwiftUI
import HHTCore
#if canImport(UIKit)
import UIKit
#endif

// The app's own calendars (issue #139): the pull-down week strip on Today, the sticker month on Timeline and the
// painted date range in Find trips. They share the grid (`MonthGrid`), the header and the per-day summaries.

/// What the calendars and the Timeline rows say about one local day.
struct DaySummary: Identifiable {
    var id: Date { day }
    var day: Date
    var trips = 0
    var distance = 0.0
    var modes: [TravelMode] = []
    var places: [String] = []
    var needsReview = 0
    var flight = false
    /// Time travelled by kind of mode; the largest gives the day its colour.
    var durations: [ModeGroup: Double] = [:]

    /// The kinds of mode used that day, most time first (ties in the enum's order, so colours don't flicker).
    var groups: [ModeGroup] {
        ModeGroup.allCases.filter { durations[$0] != nil }
            .enumerated().sorted { a, b in
                let x = durations[a.element] ?? 0, y = durations[b.element] ?? 0
                return x == y ? a.offset < b.offset : x > y
            }
            .map(\.element)
    }

    /// "7 trips, Transit, Active": the dots and sticker colours in words, for VoiceOver.
    static func spoken(_ s: DaySummary?) -> String {
        ([L("%lld trips", s?.trips ?? 0)] + (s?.groups.map(\.localizedLabel) ?? [])).joined(separator: ", ")
    }

    /// Days with trips or visits. A trip or stay across midnight counts on the day it starts.
    static func byDay(trips: [Trip], visits: [Visit], places: [Place]) -> [Date: DaySummary] {
        let cal = Calendar.current
        let places = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let visitPlace = Dictionary(visits.map { ($0.id, $0.placeID) }, uniquingKeysWith: { a, _ in a })
        var days: [Date: DaySummary] = [:]
        for t in trips {
            let d = cal.startOfDay(for: t.departure)
            var s = days[d] ?? DaySummary(day: d)
            s.trips += 1
            s.distance += t.distance
            s.durations[t.mode.group, default: 0] += t.duration
            if !s.modes.contains(t.mode) { s.modes.append(t.mode) }
            if t.needsReview { s.needsReview += 1 }
            if t.mode == .airplane { s.flight = true }
            let dest = (t.destinationVisitID.flatMap { visitPlace[$0] ?? nil } ?? t.destinationPlaceID).flatMap { places[$0] }
            if let dest, dest.isNamed, !s.places.contains(dest.displayName) { s.places.append(dest.displayName) }
            days[d] = s
        }
        for v in visits {
            let d = cal.startOfDay(for: v.arrival)
            var s = days[d] ?? DaySummary(day: d)
            if let p = v.placeID.flatMap({ places[$0] }), p.isNamed, !s.places.contains(p.displayName) { s.places.append(p.displayName) }
            days[d] = s
        }
        return days
    }

    /// The days a month's grid shows, neighbouring months' days included.
    static func load(_ store: TravelStore, grid: MonthGrid) -> [Date: DaySummary] {
        guard let from = grid.weeks.first?.first, let last = grid.weeks.last?.last,
              let to = Calendar.current.date(byAdding: .day, value: 1, to: last) else { return [:] }
        return byDay(trips: (try? store.trips(overlapping: from, to, withSegments: false)) ?? [],
                     visits: (try? store.visits(overlapping: from, to)) ?? [], places: (try? store.places()) ?? [])
    }
}

// MARK: - Shared pieces

private enum CalendarText {
    /// Days to come: quieter than Toon.muted, still 4.7:1 on white.
    static let ahead = Color(hex: 0x767088)

    static func number(_ d: Date) -> String {
        Calendar.current.component(.day, from: d).formatted(.number.locale(Lang.locale))
    }

    static func month(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: d)
    }

    static func spokenDay(_ d: Date) -> String {
        let name = d.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Lang.locale))
        return Calendar.current.isDateInToday(d) ? L("Today") + ", " + name : name
    }

    /// "Oct 12 – 18", with the year when it isn't this one.
    static func range(_ a: Date, _ b: Date) -> String {
        let f = DateIntervalFormatter()
        f.locale = Lang.locale
        let thisYear = Calendar.current.isDate(a, equalTo: Date(), toGranularity: .year)
            && Calendar.current.isDate(b, equalTo: Date(), toGranularity: .year)
        f.dateTemplate = thisYear ? "MMMd" : "MMMdyyyy"
        return f.string(from: a, to: b)
    }

    static func identifier(_ d: Date) -> String { "day-" + Fmt.ymd(d) }
}

private extension View {
    /// Calendar columns (and the title between two arrows) can't get wider than a seventh of the screen: one or two characters grow with the text size
    /// until they fill theirs, a month's name until it fills its line.
    func fitsColumn() -> some View {
        lineLimit(1).minimumScaleFactor(0.2) // a11y-check:disable line-limit-1 (two digits or a month: they shrink to fit, never truncate)
    }
}

/// Round sticker arrow in a full 44 pt target.
private struct CalendarArrowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed || !enabled
        configuration.label
            .font(.system(size: min(size, 42) * 0.44, weight: .black)) // a11y-check:disable fixed-font-size (scales with `size`)
            .foregroundStyle(Toon.ink)
            .frame(width: min(size, 42), height: min(size, 42))
            .toonCard(enabled ? Toon.paper : Toon.stone, radius: min(size, 42) / 2, shadow: pressed ? 0 : 2)
            .offset(x: configuration.isPressed ? 2 : 0, y: configuration.isPressed ? 2 : 0)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// ‹ title ›
private struct CalendarHeader<Title: View>: View {
    let previousLabel: LocalizedStringKey
    let nextLabel: LocalizedStringKey
    let canGoForward: Bool
    let step: (Int) -> Void
    @ViewBuilder var title: Title

    var body: some View {
        HStack(spacing: 0) {
            Button { step(-1) } label: { Image(systemName: "chevron.backward") }
                .buttonStyle(CalendarArrowStyle()).accessibilityLabel(previousLabel)
            title.frame(maxWidth: .infinity)
            Button { step(1) } label: { Image(systemName: "chevron.forward") }
                .buttonStyle(CalendarArrowStyle()).disabled(!canGoForward).accessibilityLabel(nextLabel)
        }
    }
}

/// A day in a grid. `.plain` would dim the days to come a second time, below a readable contrast.
private struct CalendarDayStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.92 : 1)
    }
}

private struct WeekdayRow: View {
    private var symbols: [String] {
        var c = Calendar.current
        c.locale = Lang.locale
        let s = c.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { s[($0 + c.firstWeekday - 1) % 7] }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                Text(s).font(.toon(12, .black)).foregroundStyle(Toon.muted).fitsColumn().frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)   // every day button says its weekday
    }
}

// MARK: - Today: the pull-down calendar

/// One week above the diary; pulled down it unfolds into the month, in place. Choosing a day folds it again.
struct DayCalendar: View {
    @EnvironmentObject var model: AppModel
    @Binding var day: Date
    @State private var month: Date
    @State private var days: [Date: DaySummary] = [:]
    /// 0 = one week, 1 = the whole month; anything between while a finger holds it.
    @State private var unfolded: CGFloat = 0
    @State private var pull: Pull?
    @GestureState private var touching = false
    @Namespace private var marker
    @ScaledMetric(relativeTo: .body) private var scaledRow: CGFloat = 50
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    private struct Pull {
        var from: CGFloat
        var vertical: Bool
        var across: CGFloat = 0
        /// Where the calendar would come to rest if let go now.
        var landing: CGFloat = 0
    }

    init(day: Binding<Date>) {
        _day = day
        _month = State(initialValue: MonthGrid.firstOfMonth(day.wrappedValue))
    }

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }
    private var rowHeight: CGFloat { min(scaledRow, 64) }   // two digits shrink to the column's width anyway
    private var isOpen: Bool { unfolded > 0.5 }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.42, bounce: 0.28) }

    var body: some View {
        let grid = MonthGrid(containing: month)
        let row = grid.weekIndex(of: day) ?? 0
        VStack(spacing: 0) {
            CalendarHeader(previousLabel: isOpen ? "Previous month" : "Previous week", nextLabel: isOpen ? "Next month" : "Next week",
                           canGoForward: isOpen ? month < MonthGrid.firstOfMonth(today) : day < today, step: step) {
                Button { fold(open: !isOpen) } label: {
                    HStack(spacing: 6) {
                        Text(CalendarText.month(month)).font(.toon(15, .black)).fitsColumn()
                        Image(systemName: "chevron.down").font(.toon(12, .black)).rotationEffect(.degrees(180 * unfolded)).accessibilityHidden(true)
                    }
                    .foregroundStyle(Toon.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "Shows one week" : "Shows the whole month")
                .accessibilityIdentifier("calendarTitle")
            }
            WeekdayRow()
            VStack(spacing: 0) {
                ForEach(Array(grid.weeks.enumerated()), id: \.element.first) { i, week in
                    HStack(spacing: 0) {
                        // folded away, a week isn't there at all: clipping only hides it, and it would still take
                        // taps meant for the diary below and be read by VoiceOver
                        if i == row || unfolded > 0 { ForEach(week, id: \.self) { dayButton($0, in: grid) } }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: rowHeight)
                    .opacity(i == row ? 1 : unfolded)
                }
            }
            .offset(y: -CGFloat(row) * rowHeight * (1 - unfolded))
            .frame(height: rowHeight * (1 + CGFloat(grid.weeks.count - 1) * unfolded), alignment: .top)
            .clipped()
            .contentShape(Rectangle())
            // the title button above does the same for VoiceOver
            Capsule().fill(Toon.ink).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(Rectangle())
                .onTapGesture { fold(open: !isOpen) } // a11y-check:disable tap-gesture-missing-button-trait (hidden: the title button does this)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8).padding(.top, 2)
        .toonCard(radius: 22, shadow: 4)
        .highPriorityGesture(drag(rows: grid.weeks.count))
        .onChange(of: touching) { _, now in if !now { letGo() } }
        .onChange(of: day) { _, d in month = MonthGrid.firstOfMonth(d) }
        .sensoryFeedback(.selection, trigger: day)
        .task(id: "\(model.revision)-\(month.timeIntervalSince1970)") {
            days = DaySummary.load(model.store, grid: MonthGrid(containing: month))
        }
    }

    private func dayButton(_ d: Date, in grid: MonthGrid) -> some View {
        let s = days[d]
        let selected = cal.isDate(d, inSameDayAs: day), future = d > today
        return Button { choose(d) } label: {
            VStack(spacing: 3) {
                Text(CalendarText.number(d))
                    .font(.toon(17, future ? .medium : .black).monospacedDigit()).fitsColumn()
                    .foregroundStyle(future ? CalendarText.ahead : selected || grid.contains(d) ? Toon.ink : Toon.muted)
                    .padding(.horizontal, 5)
                    .overlay(alignment: .bottom) {
                        if cal.isDate(d, inSameDayAs: today) && !selected { Capsule().fill(Toon.accent).frame(height: 3).offset(y: 1) }
                    }
                HStack(spacing: 2) {
                    ForEach((s?.groups ?? []).prefix(3), id: \.self) { g in
                        Circle().fill(g.color).overlay(Circle().strokeBorder(Toon.ink, lineWidth: 1.5)).frame(width: 8, height: 8)
                    }
                }
                .frame(height: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if selected {
                    Color.clear.frame(width: 40, height: rowHeight - 6)
                        .toonCard(Toon.accent, radius: 13, shadow: 2.5).tilt(-4)
                        .matchedGeometryEffect(id: "day", in: marker)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CalendarDayStyle())
        .disabled(future)
        .accessibilityLabel(CalendarText.spokenDay(d))
        .accessibilityValue(future ? "" : DaySummary.spoken(s))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(CalendarText.identifier(d))
    }

    private func choose(_ d: Date) {
        withAnimation(spring) {
            day = min(d, today)
            month = MonthGrid.firstOfMonth(day)
            unfolded = 0
        }
    }

    private func fold(open: Bool) {
        withAnimation(spring) {
            unfolded = open ? 1 : 0
            if !open { month = MonthGrid.firstOfMonth(day) }   // back from browsing another month
        }
    }

    /// A month at a time when unfolded (the day stays), otherwise the same weekday a week away.
    private func step(_ n: Int) {
        if isOpen {
            guard let m = cal.date(byAdding: .month, value: n, to: month), m <= today else { return }
            withAnimation(spring) { month = m }
        } else if let d = cal.date(byAdding: .day, value: 7 * n, to: day), n < 0 || day < today {
            withAnimation(spring) {
                day = min(cal.startOfDay(for: d), today)
                month = MonthGrid.firstOfMonth(day)
            }
        }
    }

    private func drag(rows: Int) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($touching) { _, on, _ in on = true }
            .onChanged { v in
                var p = pull ?? Pull(from: unfolded.rounded(), vertical: abs(v.translation.height) > abs(v.translation.width))
                let travel = rowHeight * CGFloat(max(1, rows - 1))
                p.across = v.translation.width
                p.landing = p.from + v.predictedEndTranslation.height / travel
                pull = p
                if p.vertical { unfolded = min(1, max(0, p.from + v.translation.height / travel)) }
            }
    }

    /// Runs when the finger lifts, and when the system takes the touch away.
    private func letGo() {
        guard let p = pull else { return }
        pull = nil
        if p.vertical {
            fold(open: p.landing > 0.5)
        } else if abs(p.across) > 40 {
            step((p.across < 0) == (direction == .leftToRight) ? 1 : -1)
        }
    }
}

// MARK: - Timeline: the sticker month

/// Every day out is a sticker: its colour is how you mostly travelled, its size how many trips. Tapping one opens the
/// day's summary under its week.
struct StickerMonth: View {
    let days: [Date: DaySummary]
    let onOpen: (Date) -> Void
    @State private var month = MonthGrid.firstOfMonth(Date())
    @State private var picked: Date?
    @State private var filter: ModeGroup?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.25) }

    var body: some View {
        let grid = MonthGrid(containing: month)
        VStack(alignment: .leading, spacing: 12) {
            filters
            VStack(spacing: 0) {
                CalendarHeader(previousLabel: "Previous month", nextLabel: "Next month",
                               canGoForward: month < MonthGrid.firstOfMonth(today), step: step) {
                    Text(CalendarText.month(month))
                        .font(.toon(16, .bold)).foregroundStyle(.white).fitsColumn()
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Toon.ink))
                        .tilt(-2)
                        .accessibilityAddTraits(.isHeader)
                }
                WeekdayRow().padding(.top, 2)
                ForEach(Array(grid.weeks.enumerated()), id: \.element.first) { r, week in
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.element) { c, d in
                            if grid.contains(d) { sticker(d, tilt: Self.tilts[(r + c) % 7]) } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    .frame(height: 48)
                    if let picked, let column = week.firstIndex(of: picked), grid.contains(picked) {
                        peek(picked, column: column)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: UnitPoint(x: (CGFloat(column) + 0.5) / 7, y: 0)).combined(with: .opacity))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(total(grid)).font(.toon(13, .heavy)).foregroundStyle(Toon.ink)
                    Text("Bigger sticker, more trips").font(.toon(12, .bold)).foregroundStyle(Toon.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.top, 8)
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 12)
            .toonCard(radius: 22, shadow: 4)
        }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private static let tilts: [Double] = [-3, 2, -1, 3, -2, 1, -3]

    /// Only the kinds of mode in the diary; one kind needs no filter.
    @ViewBuilder private var filters: some View {
        let used = ModeGroup.allCases.filter { g in days.values.contains { $0.durations[g] != nil } }
        if used.count > 1 {
            ToonFlow {
                filterPill(L("All"), on: filter == nil, fill: Toon.ink, text: .white) { filter = nil }
                ForEach(used, id: \.self) { g in
                    filterPill(g.localizedLabel, on: filter == g, fill: g.color, text: Toon.ink) { filter = filter == g ? nil : g }
                }
            }
        }
    }

    private func filterPill(_ title: String, on: Bool, fill: Color, text: Color, action: @escaping () -> Void) -> some View {
        Button { withAnimation(spring, action) } label: { Text(verbatim: title) }
            .buttonStyle(ToonButtonStyle(fill: on ? fill : Toon.paper, height: 36, shadow: on ? 0 : 2.5, text: on ? text : Toon.ink))
            .padding(.vertical, 2)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func matches(_ s: DaySummary) -> Bool { s.trips > 0 && (filter.map { s.durations[$0] != nil } ?? true) }

    private func sticker(_ d: Date, tilt: Double) -> some View {
        let s = days[d], future = d > today
        let hit = s.map(matches) ?? false
        let on = picked == d
        let trips = s?.trips ?? 0
        let size: CGFloat = !hit ? 32 : trips > 4 ? 42 : trips > 2 ? 37 : 32
        return Button { withAnimation(spring) { picked = on ? nil : d } } label: {
            Text(CalendarText.number(d))
                .font(.toon(15, future ? .medium : .black).monospacedDigit()).fitsColumn()
                .foregroundStyle(future ? CalendarText.ahead : hit ? Toon.ink : Toon.muted)
                .padding(4)
                .frame(width: size, height: size)
                .background {
                    if hit {
                        Color.clear.toonCard(filter?.color ?? s?.groups.first?.color ?? Toon.stone, radius: 12, shadow: on ? 0 : 2)
                    } else if on || cal.isDate(d, inSameDayAs: today) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Toon.ink, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    }
                }
                .tilt(hit && !on ? tilt : 0)
                .scaleEffect(on ? 1.06 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(CalendarDayStyle())
        .disabled(future)
        .accessibilityLabel(CalendarText.spokenDay(d))
        .accessibilityValue(future ? "" : DaySummary.spoken(s))
        .accessibilityHint("Shows the day under its week")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(CalendarText.identifier(d))
    }

    private func peek(_ d: Date, column: Int) -> some View {
        let s = days[d]
        return VStack(alignment: .leading, spacing: 8) {
            ToonRowStack(spacing: 8) {
                Text(Fmt.shortDay(d))
                Spacer(minLength: 0)
                Text(L("%lld trips", s?.trips ?? 0) + " · " + Fmt.distance(s?.distance ?? 0))
            }
            .font(.toon(12, .heavy)).foregroundStyle(Toon.muted)
            Text(s.flatMap { $0.places.isEmpty ? nil : $0.places.prefix(5).joined(separator: " → ") } ?? L("A quiet day. Nothing recorded here."))
                .font(.toon(15, .heavy)).foregroundStyle(Toon.ink).fixedSize(horizontal: false, vertical: true)
            ToonRowStack(spacing: 8) {
                HStack(spacing: 4) { ForEach((s?.modes ?? []).prefix(4)) { ModeIcon(mode: $0, size: 26) } }
                if let n = s?.needsReview, n > 0 { ToonBadge(text: "\(n) to check") }
                Spacer(minLength: 0)
                Button { onOpen(d) } label: { Text("Open day") }
                    .buttonStyle(ToonButtonStyle(fill: Toon.sun, height: 36))
                    .accessibilityIdentifier("openDay")
            }
        }
        .padding(.horizontal, 13).padding(.top, 18).padding(.bottom, 12)
        .background { PeekBubble(tip: (CGFloat(column) + 0.5) / 7).fill(Toon.cream) }
        .overlay { PeekBubble(tip: (CGFloat(column) + 0.5) / 7).stroke(Toon.ink, style: StrokeStyle(lineWidth: Toon.line, lineJoin: .round)) }
        .padding(.vertical, 5)
    }

    private func total(_ grid: MonthGrid) -> String {
        let shown = days.values.filter { grid.contains($0.day) && matches($0) }
        if let filter { return filter.localizedLabel + ": " + L("%lld days", shown.count) }
        return [L("%lld trips", shown.reduce(0) { $0 + $1.trips }), Fmt.distance(shown.reduce(0) { $0 + $1.distance }),
                L("%lld active days", shown.count)].joined(separator: " · ")
    }

    private func step(_ n: Int) {
        guard let m = cal.date(byAdding: .month, value: n, to: month), m <= today else { return }
        withAnimation(spring) {
            month = m
            picked = nil
        }
    }
}

/// Rounded box with a pointer on its top edge, `tip` of the way across (mirrored in right-to-left languages).
private struct PeekBubble: Shape {
    var tip: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = CGRect(x: rect.minX, y: rect.minY + 8, width: rect.width, height: rect.height - 8)
        let x = min(max(rect.minX + rect.width * tip, r.minX + 24), r.maxX - 24), c: CGFloat = 15
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: x - 9, y: r.minY))
        p.addLine(to: CGPoint(x: x, y: rect.minY))
        p.addLine(to: CGPoint(x: x + 9, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: c)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: c)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: c)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: c)
        p.closeSubpath()
        return p
    }
}

// MARK: - Find trips: the painted range

/// Paint across days to pick a range, drag either end to adjust it, or tap the first day and then the last.
struct RangeCalendar: View {
    @Binding var range: DayRangeSelection
    @State private var month: Date
    @State private var anchor: Date?
    @ScaledMetric(relativeTo: .body) private var scaledRow: CGFloat = 46
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    init(range: Binding<DayRangeSelection>) {
        _range = range
        _month = State(initialValue: MonthGrid.firstOfMonth(range.wrappedValue.end))
    }

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }
    private var rowHeight: CGFloat { min(scaledRow, 60) }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.3) }

    var body: some View {
        let grid = MonthGrid(containing: month)
        VStack(alignment: .leading, spacing: 12) {
            ToonFlow {
                ForEach(presets, id: \.title) { p in
                    let on = p.range == range
                    Button {
                        withAnimation(spring) {
                            range = p.range
                            month = MonthGrid.firstOfMonth(p.range.end)
                        }
                    } label: { Text(L(p.title)) }
                        .buttonStyle(ToonButtonStyle(fill: on ? Toon.sun : Toon.paper, height: 36, shadow: on ? 0 : 2.5))
                        .padding(.vertical, 2)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            VStack(spacing: 0) {
                CalendarHeader(previousLabel: "Previous month", nextLabel: "Next month",
                               canGoForward: month < MonthGrid.firstOfMonth(today), step: step) {
                    Text(CalendarText.month(month)).font(.toon(16, .black)).foregroundStyle(Toon.ink).fitsColumn()
                        .accessibilityAddTraits(.isHeader)
                }
                WeekdayRow().padding(.top, 2)
                VStack(spacing: 0) {
                    ForEach(grid.weeks, id: \.first) { week in
                        HStack(spacing: 0) {
                            ForEach(week, id: \.self) { d in
                                if grid.contains(d) { dayButton(d) } else { Color.clear.frame(maxWidth: .infinity) }
                            }
                        }
                        .frame(height: rowHeight)
                        .background { ribbon(week, in: grid) }
                    }
                }
                #if canImport(UIKit)
                .overlay {
                    PaintSurface(canGrab: { p, size in
                        guard let d = tappableDay(at: p, in: size, grid) else { return false }
                        return range.start != range.end && (d == range.start || d == range.end)
                    }, onEvent: { event, p, size in
                        if event == .tap {
                            if let d = tappableDay(at: p, in: size, grid) { withAnimation(spring) { range.tap(d) } }
                        } else {
                            paint(event, day(at: p, in: size, grid))
                        }
                    })
                }
                #endif
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 10)
            .toonCard(radius: 22, shadow: 4)
        }
        .sensoryFeedback(.selection, trigger: range)
    }

    private var presets: [(title: String, range: DayRangeSelection)] {
        guard let week = cal.dateInterval(of: .weekOfYear, for: today)?.start,
              let lastWeek = cal.date(byAdding: .day, value: -7, to: week), let lastWeekEnd = cal.date(byAdding: .day, value: -1, to: week),
              let monthAgo = cal.date(byAdding: .day, value: -29, to: today) else { return [] }
        return [("This week", DayRangeSelection(week, today)), ("Last week", DayRangeSelection(lastWeek, lastWeekEnd)),
                ("Last 30 days", DayRangeSelection(monthAgo, today))]
    }

    private func dayButton(_ d: Date) -> some View {
        let cap = d == range.start || d == range.end, future = d > today
        return Button { withAnimation(spring) { range.tap(d) } } label: {
            Text(CalendarText.number(d))
                .font(.toon(16, future ? .medium : .black).monospacedDigit()).fitsColumn()
                .foregroundStyle(future ? CalendarText.ahead : Toon.ink)
                .padding(4)
                .frame(width: 38, height: rowHeight - 6)
                .background { if cap { Color.clear.toonCard(Toon.accent, radius: 12, shadow: 2).tilt(d == range.start ? -4 : 4) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(CalendarDayStyle())
        .disabled(future)
        .accessibilityLabel(CalendarText.spokenDay(d))
        .accessibilityHint(range.awaitingEnd ? "Sets the last day" : "Sets the first day")
        .accessibilityAddTraits(range.contains(d) ? .isSelected : [])
        .accessibilityIdentifier(CalendarText.identifier(d))
    }

    /// The range's stretch of one week, round where the range starts and ends, nearly square where it runs on.
    @ViewBuilder private func ribbon(_ week: [Date], in grid: MonthGrid) -> some View {
        let columns = week.indices.filter { grid.contains(week[$0]) && range.contains(week[$0]) }
        if let first = columns.first, let last = columns.last, range.start != range.end {
            GeometryReader { g in
                let w = g.size.width / 7
                let a: CGFloat = week[first] == range.start ? 13 : 5, b: CGFloat = week[last] == range.end ? 13 : 5
                let shape = UnevenRoundedRectangle(topLeadingRadius: a, bottomLeadingRadius: a, bottomTrailingRadius: b, topTrailingRadius: b,
                                                   style: .continuous)
                shape.fill(Toon.sun).overlay(shape.strokeBorder(Toon.ink, lineWidth: Toon.line))
                    .frame(width: w * CGFloat(columns.count) - 4, height: g.size.height - 12)
                    .padding(.leading, w * CGFloat(first) + 2).padding(.top, 6)
            }
        }
    }

    private func step(_ n: Int) {
        guard let m = cal.date(byAdding: .month, value: n, to: month), m <= today else { return }
        withAnimation(spring) { month = m }
    }

    private func cell(at p: CGPoint, in size: CGSize) -> (row: Int, column: Int) {
        let x = direction == .leftToRight ? p.x : size.width - p.x
        return (Int((p.y / rowHeight).rounded(.down)), Int((x / max(1, size.width / 7)).rounded(.down)))
    }

    /// The nearest day to a dragging finger: past the month's edge or today, the range stops there.
    private func day(at p: CGPoint, in size: CGSize, _ grid: MonthGrid) -> Date {
        let c = cell(at: p, in: size)
        return min(grid.day(row: c.row, column: c.column), today)
    }

    /// The day right under a finger; nil on blank cells and days to come, which can't be chosen.
    private func tappableDay(at p: CGPoint, in size: CGSize, _ grid: MonthGrid) -> Date? {
        let c = cell(at: p, in: size)
        return grid.ownDay(row: c.row, column: c.column).flatMap { $0 > today ? nil : $0 }
    }

    #if canImport(UIKit)
    private func paint(_ event: PaintSurface.Event, _ d: Date) {
        withAnimation(spring) {
            switch event {
            case .tap: break   // needs the exact day, not the nearest one: see `tappableDay`
            case .began:
                anchor = range.anchor(grabbing: d)
            case .moved:
                let a = anchor ?? d
                if anchor == nil { anchor = a }
                range.paint(from: a, to: d)
            case .ended:
                anchor = nil
            }
        }
    }
    #endif
}

#if canImport(UIKit)
/// Touches for `RangeCalendar`. The calendar sits in a scrolling list, and a SwiftUI drag gesture either loses to the
/// scroll view or blocks it. This pan starts for a sideways finger or one that grabs an end of the range; anything else
/// is left to the list. VoiceOver never sees it: it uses the day buttons underneath.
private struct PaintSurface: UIViewRepresentable {
    enum Event { case tap, began, moved, ended }

    /// Whether a drag from here holds an end of the range (then it may also go straight up or down).
    var canGrab: (CGPoint, CGSize) -> Bool
    var onEvent: (Event, CGPoint, CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped)))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.surface = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: PaintSurface

        init(_ surface: PaintSurface) { self.surface = surface }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            surface.onEvent(.tap, g.location(in: v), v.bounds.size)
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let p = g.location(in: v)
            switch g.state {
            case .began:
                surface.onEvent(.began, start(of: g, in: v), v.bounds.size)
                surface.onEvent(.moved, p, v.bounds.size)
            case .changed: surface.onEvent(.moved, p, v.bounds.size)
            case .ended, .cancelled, .failed: surface.onEvent(.ended, p, v.bounds.size)
            default: break
            }
        }

        /// A pan is recognised a few points into the drag; the range starts where the finger went down.
        private func start(of g: UIPanGestureRecognizer, in v: UIView) -> CGPoint {
            let p = g.location(in: v), t = g.translation(in: v)
            return CGPoint(x: p.x - t.x, y: p.y - t.y)
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let v = pan.view else { return true }
            let t = pan.translation(in: v)
            return abs(t.x) > abs(t.y) || surface.canGrab(start(of: pan, in: v), v.bounds.size)
        }

        /// The list waits until this pan has said no.
        func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
#endif

/// What the painted range adds up to.
struct RangeSummaryCard: View {
    let range: DayRangeSelection
    let trips: Int
    let distance: Double

    var body: some View {
        ToonRowStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CalendarText.range(range.start, range.end)).font(.toon(17, .black)).foregroundStyle(.white)
                Text(range.awaitingEnd ? L("Now tap the last day") : L("%lld days", range.dayCount())).font(.toon(13, .bold)).foregroundStyle(Toon.ground)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("%lld trips", trips)).font(.toon(17, .black)).foregroundStyle(.white).contentTransition(.numericText())
                Text(Fmt.distance(distance)).font(.toon(13, .bold)).foregroundStyle(Toon.ground)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Toon.ink))
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Toon.accent).offset(x: 4, y: 4))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rangeSummary")
    }
}
