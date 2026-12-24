import SwiftUI
import HHTCore

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @State private var months: [(month: Date, days: [DaySummary])] = []
    @State private var flightsCount = 0
    /// The same summaries by day, for the calendar.
    @State private var days: [Date: DaySummary] = [:]
    @State private var openedDay: Date?

    var body: some View {
        List {
            if model.isProcessing || model.inferenceFailure != nil {
                Section { InferenceStatusBanner().toonRow(top: 8, bottom: 8) }
            }
            Section {
                StickerMonth(days: days) { openedDay = $0 }.toonRow(top: 8, bottom: 10)
            }
            Section {
                shortcut("line.3.horizontal.decrease.circle", Toon.paper, "Find trips…", tilt: -1) { TripSearchView() }
                shortcut("airplane", Toon.aqua, "Flights", count: flightsCount, tilt: 1) { FlightsView() }
                shortcut("calendar.badge.clock", Toon.bubblegum, "Life phases", tilt: -0.5) { LifePhasesView() }
            }
            ForEach(months, id: \.month) { m in
                Section {
                    ForEach(m.days) { d in
                        DayRow(summary: d)
                            .background(NavigationLink { DayView(day: d.day, fixedDay: true) } label: { EmptyView() }.opacity(0))
                            .toonRow(top: 7, bottom: 7)
                    }
                } header: {
                    Text(monthTitle(m.month))
                        .font(.toon(16, .bold)).foregroundStyle(.white).textCase(nil)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Toon.ink))
                        .tilt(-2)
                        .padding(.vertical, 4)
                        .toonSectionText()
                }
            }
            if months.isEmpty {
                HStack(spacing: 12) {
                    Mascot(size: 44)
                    Text("No trips yet. Your history will build up here day by day.")
                        .font(.toon(14, .bold)).foregroundStyle(Toon.muted)
                }
                .toonRow()
            }
        }
        .listSectionSpacing(.compact)
        .groupedList()
        .navigationTitle("Timeline")
        .navigationDestination(item: $openedDay) { DayView(day: $0, fixedDay: true) }
        .task(id: model.revision) { load() }
    }

    private func shortcut<D: View>(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, count: Int = 0, tilt: Double,
                                   @ViewBuilder destination: @escaping () -> D) -> some View {
        HStack(spacing: 12) {
            ToonChip(symbol: symbol, color: color, size: 36)
            Text(title).font(.toon(16, .heavy)).foregroundStyle(Toon.ink)
            Spacer()
            if count > 0 {
                Text("\(count)").font(.toon(12, .black)).foregroundStyle(.white)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(Capsule().fill(Toon.ink))
            }
            Image(systemName: "chevron.right").font(.toon(14, .heavy)).foregroundStyle(Toon.ink).accessibilityHidden(true)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .toonCard(radius: 18, shadow: 3)
        .tilt(tilt)
        .background(NavigationLink { destination() } label: { EmptyView() }.opacity(0))
        .toonRow(top: 6, bottom: 6)
    }

    private func monthTitle(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Lang.locale
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: d)
    }

    private func load() {
        let cal = Calendar.current
        days = DaySummary.byDay(trips: (try? model.store.allTrips()) ?? [], visits: (try? model.store.allVisits()) ?? [],
                                places: (try? model.store.places()) ?? [])
        let grouped = Dictionary(grouping: days.values) { MonthGrid.firstOfMonth($0.day, calendar: cal) }
        months = grouped.map { (month: $0.key, days: $0.value.sorted { $0.day > $1.day }) }.sorted { $0.month > $1.month }
        flightsCount = ((try? model.store.flights()) ?? []).count
    }
}

struct DayRow: View {
    let summary: DaySummary

    private var isToday: Bool { Calendar.current.isDateInToday(summary.day) }

    var body: some View {
        ToonRowStack {
            VStack(spacing: 0) {
                Text(summary.day.formatted(.dateTime.day().locale(Lang.locale))).font(.toon(24, .bold)).monospacedDigit()
                Text(summary.day.formatted(.dateTime.weekday(.abbreviated).locale(Lang.locale)).uppercased()).font(.toon(11, .black))
            }
            .foregroundStyle(Toon.ink)
            .frame(minWidth: 54, minHeight: 58)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isToday ? Toon.accent : Toon.cream))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Toon.ink, lineWidth: Toon.line))
            VStack(alignment: .leading, spacing: 6) {
                ToonRowStack(spacing: 6) {
                    if summary.flight { Image(systemName: "airplane").font(.toon(13, .bold)).foregroundStyle(Toon.ink).accessibilityLabel("Flight") }
                    Text(summary.places.isEmpty ? Fmt.shortDay(summary.day) : summary.places.prefix(4).joined(separator: " → "))
                        .font(.toon(14, .heavy)).foregroundStyle(Toon.ink).toonLineLimit(2)
                    Spacer(minLength: 0)
                    if summary.needsReview > 0 { ToonBadge(text: "\(summary.needsReview) to check") }
                }
                ToonRowStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(summary.modes.prefix(4)) { m in ModeIcon(mode: m, size: 24) }
                    }
                    Text(L("%lld trips", summary.trips) + " · " + Fmt.distance(summary.distance))
                        .font(.toon(12, .bold)).foregroundStyle(Toon.muted).toonLineLimit(1, minScale: 0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .toonCard(radius: 20, shadow: 4)
    }
}

/// Simple filter-based query over the trip table (brief §15).
struct TripSearchView: View {
    @EnvironmentObject var model: AppModel
    @State private var mode: TravelMode?
    @State private var placeID: String?
    @State private var range = DayRangeSelection(Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date(), Date())
    @State private var afterHour = 0
    @State private var weekendsOnly = false
    @State private var places: [Place] = []
    @State private var results: [Trip] = []
    @State private var names: [String: String] = [:]
    @State private var selected: IDBox?

    var body: some View {
        List {
            Section {
                RangeCalendar(range: $range).toonRow(top: 8, bottom: 8)
                RangeSummaryCard(range: range, trips: results.count, distance: results.reduce(0) { $0 + $1.distance }).toonRow(top: 6, bottom: 10)
            }
            Section {
                Picker("Mode", selection: $mode) {
                    Text("Any").tag(TravelMode?.none)
                    ForEach(TravelMode.allCases) { m in Text(m.localizedLabel).tag(TravelMode?.some(m)) }
                }
                Picker("Origin or destination", selection: $placeID) {
                    Text("Any").tag(String?.none)
                    ForEach(places) { p in Text(p.displayName).tag(String?.some(p.id)) }
                }
                // a literal title (key "Departing after %@"): the a11y check reads it as the Stepper's label
                Stepper("Departing after \(String(format: "%02d:00", afterHour))", value: $afterHour, in: 0...23)
                Toggle("Weekends only", isOn: $weekendsOnly)
            } header: { Text("Filters").toonSectionText() }
            Section {
                ForEach(results) { t in
                    Button { selected = IDBox(id: t.id) } label: {
                        HStack {
                            ModeIcon(mode: t.mode, size: 24)
                            VStack(alignment: .leading) {
                                Text(names[t.id] ?? "").font(.subheadline).foregroundStyle(.primary)
                                Text("\(Fmt.shortDay(t.departure)) \(Fmt.time(t.departure)) · \(Fmt.distance(t.distance)) · \(Fmt.duration(t.duration))")
                                    .font(.caption).foregroundStyle(Toon.muted)
                            }
                        }
                    }
                }
            } header: { Text(L("%lld trips", results.count) + " · " + Fmt.distance(results.reduce(0) { $0 + $1.distance })).toonSectionText() }
        }
        .toonBackground()
        .navigationTitle("Find trips")
        .inlineTitle()
        .sheet(item: $selected) { b in TripDetailView(tripID: b.id).environmentObject(model) }
        .task { places = ((try? model.store.places()) ?? []).filter(\.isNamed) }
        .task(id: "\(mode?.rawValue ?? "")\(placeID ?? "")\(range.start)\(range.end)\(afterHour)\(weekendsOnly)\(model.revision)") {
            // a range being painted changes many times a second: search when the finger rests on a day
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled { search() }
        }
    }

    private func search() {
        let cal = Calendar.current
        let start = range.start
        let end = cal.date(byAdding: .day, value: 1, to: range.end) ?? range.end
        var trips = ((try? model.store.trips(overlapping: start, end, withSegments: false)) ?? []).filter { $0.departure >= start && $0.departure < end }
        if let mode { trips = trips.filter { $0.mode == mode } }
        if afterHour > 0 { trips = trips.filter { cal.component(.hour, from: $0.departure) >= afterHour } }
        if weekendsOnly { trips = trips.filter { cal.isDateInWeekend($0.departure) } }
        var n: [String: String] = [:]
        var keep: [Trip] = []
        for t in trips {
            let o = (t.originVisitID.flatMap { try? model.store.visit($0) }?.placeID ?? t.originPlaceID)
            let d = (t.destinationVisitID.flatMap { try? model.store.visit($0) }?.placeID ?? t.destinationPlaceID)
            if let placeID, o != placeID && d != placeID { continue }
            let on = o.flatMap { try? model.store.place($0) }?.displayName ?? "?"
            let dn = d.flatMap { try? model.store.place($0) }?.displayName ?? "?"
            n[t.id] = "\(on) → \(dn)"
            keep.append(t)
        }
        names = n
        results = keep.reversed()
    }
}
