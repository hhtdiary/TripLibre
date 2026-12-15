import SwiftUI
import MapKit
import HHTCore

struct PlacesView: View {
    @EnvironmentObject var model: AppModel
    enum Sort: String, CaseIterable, Identifiable {
        case time = "Time", visits = "Visits", recent = "Recent", name = "Name"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .time: return L("Most time")
            case .visits: return L("Visits")
            case .recent: return L("Recent")
            case .name: return L("A–Z")
            }
        }
    }

    @State private var places: [Place] = []
    @State private var stats: [String: TravelStore.PlaceStats] = [:]
    @State private var groups: [PlaceGroup] = []
    @State private var groupStats: [String: TravelStore.PlaceStats] = [:]
    /// Issue #123: show each brand as one tile (its places added up), or every place on its own.
    @AppStorage("placesByBrand") private var byBrand = true
    @State private var query = ""
    @State private var sort: Sort = .time
    @State private var namedOnly = false
    @State private var pendingDelete: Place?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two tiles to a row, one at accessibility text sizes.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 16), count: typeSize.isAccessibilitySize ? 1 : 2)
    }
    private let tilts: [Double] = [-1.5, 1.5, 1, -1, -1, 1.5]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("%lld spots on your map", places.count))
                    .font(.toon(15, .heavy)).foregroundStyle(Toon.muted)
                searchField
                ToonFlow {
                    ForEach(Sort.allCases) { s in pill(s.title, on: sort == s) { sort = s } }
                    pill(L("Named"), on: namedOnly, icon: namedOnly ? "checkmark" : nil) { namedOnly.toggle() }
                    if !groups.isEmpty {
                        pill(L("By brand"), on: byBrand, icon: byBrand ? "checkmark" : nil) { byBrand.toggle() }
                    }
                }
                .padding(.vertical, 4).padding(.trailing, 4)

                let items = tiles
                let unnamed = shown.filter { !$0.isNamed && !inShownBrand($0) }
                if items.isEmpty && unnamed.isEmpty {
                    HStack(spacing: 12) {
                        Mascot(size: 44)
                        Text(query.isEmpty ? L("No places yet. They appear once you've stayed somewhere a few minutes.")
                                           : L("No places match “%@”.", query))
                            .font(.toon(14, .bold)).foregroundStyle(Toon.muted)
                    }
                    .padding(.top, 8)
                }
                if !items.isEmpty {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            switch item {
                            case .place(let p):
                                NavigationLink { PlaceDetailView(placeID: p.id) } label: {
                                    PlaceTile(place: p, stats: stats[p.id]).tilt(tilts[i % tilts.count])
                                }
                                .buttonStyle(.plain)
                                .contextMenu { deleteButton(p) } // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                            case .brand(let g, let members):
                                NavigationLink { PlaceGroupDetailView(groupID: g.id) } label: {
                                    PlaceGroupTile(group: g, places: members, stats: groupStats[g.id]).tilt(tilts[i % tilts.count])
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                if !unnamed.isEmpty {
                    SectionLabel(text: "Waiting for a name").padding(.top, 6)
                    ForEach(unnamed) { p in
                        NavigationLink { PlaceDetailView(placeID: p.id) } label: {
                            UnnamedPlaceRow(place: p, stats: stats[p.id])
                        }
                        .buttonStyle(.plain)
                        .contextMenu { deleteButton(p) } // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(ToonBackground())
        .navigationTitle("Places")
        .confirmationDialog(pendingDelete.flatMap { $0.isNamed ? L("Delete %@?", $0.displayName) : nil } ?? L("Delete this place?"), // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { p in
            Button(L("Delete place and its %lld visits", stats[p.id]?.visitCount ?? 0), role: .destructive) { // a11y-check:disable duplicate-button-label (each one is in a different sheet or screen)
                model.perform { try model.edit.deletePlace(p.id) }
            }
        } message: { _ in Text(L(PlaceDeletion.explanation)) }
        .task(id: model.revision) {
            places = (try? model.store.places()) ?? []
            stats = (try? model.store.placeStats()) ?? [:]
            groups = (try? model.store.placeGroups()) ?? []
            groupStats = (try? model.store.placeGroupStats()) ?? [:]
        }
    }

    /// A tile in the grid: a named place, or (by brand) a brand standing for all its places.
    enum Tile: Identifiable {
        case place(Place)
        case brand(PlaceGroup, [Place])
        var id: String {
            switch self {
            case .place(let p): return p.id
            case .brand(let g, _): return "brand:" + g.id
            }
        }
    }

    /// Whether `p` is shown inside a brand tile instead of on its own.
    private func inShownBrand(_ p: Place) -> Bool {
        byBrand && p.groupID.map { id in groups.contains { $0.id == id } } == true
    }

    /// Named places, and by brand each brand once (its places' total) where one of its places is shown, sorted together.
    private var tiles: [Tile] {
        let ps = shown
        var out: [Tile] = ps.filter { $0.isNamed && !inShownBrand($0) }.map { .place($0) }
        if byBrand {
            for g in groups {
                let members = places.filter { $0.groupID == g.id }
                let matchesQuery = !query.isEmpty && g.name.localizedCaseInsensitiveContains(query)
                if !members.isEmpty, matchesQuery || ps.contains(where: { $0.groupID == g.id }) { out.append(.brand(g, members)) }
            }
        }
        func st(_ t: Tile) -> TravelStore.PlaceStats? {
            switch t {
            case .place(let p): return stats[p.id]
            case .brand(let g, _): return groupStats[g.id]
            }
        }
        func name(_ t: Tile) -> String {
            switch t {
            case .place(let p): return p.displayName
            case .brand(let g, _): return g.name
            }
        }
        switch sort {
        case .time: return out.sorted { (st($0)?.totalDwell ?? 0) > (st($1)?.totalDwell ?? 0) }
        case .visits: return out.sorted { (st($0)?.visitCount ?? 0) > (st($1)?.visitCount ?? 0) }
        case .recent: return out.sorted { (st($0)?.lastVisit ?? .distantPast) > (st($1)?.lastVisit ?? .distantPast) }
        case .name: return out.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
        }
    }

    private func deleteButton(_ p: Place) -> some View {
        Button(role: .destructive) { pendingDelete = p } label: { Label("Delete place", systemImage: "trash") }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            // fixed: a magnifier that grows takes the width the search text needs (Apple's audit reports it clipped)
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .bold)) // a11y-check:disable fixed-font-size
                .foregroundStyle(Toon.ink).accessibilityHidden(true)
            TextField("Search places", text: $query) // a11y-check:disable textfield-missing-label (the magnifier is its visible label)
                .font(.toon(15, .bold)).foregroundStyle(Toon.ink)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Toon.muted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .toonCard(radius: 25, shadow: 3)
    }

    private func pill(_ title: String, on: Bool, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).fontWeight(.black).accessibilityHidden(true) }
                Text(title)
            }
        }
        .buttonStyle(ToonButtonStyle(fill: on ? Toon.ink : Toon.paper, height: 36, fontSize: 13,
                                     shadow: on ? 0 : 2, text: on ? .white : Toon.ink))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var shown: [Place] {
        var ps = places
        if namedOnly { ps = ps.filter(\.isNamed) }
        if !query.isEmpty {
            ps = ps.filter { $0.displayName.localizedCaseInsensitiveContains(query) || ($0.code ?? "").localizedCaseInsensitiveContains(query)
                || ($0.city ?? "").localizedCaseInsensitiveContains(query) }
        }
        switch sort {
        case .time: return ps.sorted { (stats[$0.id]?.totalDwell ?? 0) > (stats[$1.id]?.totalDwell ?? 0) }
        case .visits: return ps.sorted { (stats[$0.id]?.visitCount ?? 0) > (stats[$1.id]?.visitCount ?? 0) }
        case .recent: return ps.sorted { (stats[$0.id]?.lastVisit ?? .distantPast) > (stats[$1.id]?.lastVisit ?? .distantPast) }
        case .name: return ps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }
}

/// Named place as a square sticker in the two-column grid.
struct PlaceTile: View {
    /// grows with the icon inside it
    @ScaledMetric(relativeTo: .subheadline) private var badge: CGFloat = 30
    let place: Place
    let stats: TravelStore.PlaceStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToonChip(symbol: place.category?.symbol ?? "mappin", color: place.toonColor, size: 52, label: place.category?.localizedLabel)
            Text(place.displayName)
                .font(.toon(18, .bold)).foregroundStyle(Toon.ink)
                .toonLineLimit(2).multilineTextAlignment(.leading)
            Text(L("%lld visits", stats?.visitCount ?? 0) + " · " + Fmt.hours(stats?.totalDwell ?? 0)
                 + (stats?.lastVisit.map { "\n" + L("last %@", Fmt.shortDay($0)) } ?? ""))
                .font(.toon(12, .bold)).foregroundStyle(Toon.muted)
                .toonLineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .padding(14)
        .toonCard(radius: 22, shadow: 4)
        .overlay(alignment: .topTrailing) {
            if place.favorite {
                Image(systemName: "star.fill").font(.toon(14, .bold)).foregroundStyle(Toon.ink)
                    .frame(width: badge, height: badge)
                    .background(Circle().fill(Toon.sun))
                    .overlay(Circle().strokeBorder(Toon.ink, lineWidth: 2))
                    .offset(x: 8, y: -8)
                    .accessibilityLabel("Favorite")
            }
        }
    }
}

/// Unnamed place: dashed sticker with a "Name it" nudge (the whole row opens the place).
struct UnnamedPlaceRow: View {
    let place: Place
    let stats: TravelStore.PlaceStats?

    var body: some View {
        ToonRowStack {
            ToonChip(symbol: place.category?.symbol ?? "mappin", color: Toon.stone, size: 46, label: place.category?.localizedLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.address ?? L("Unnamed place")).font(.toon(15, .heavy)).foregroundStyle(Toon.ink).toonLineLimit(2)
                Text(L("%lld visits", stats?.visitCount ?? 0) + " · " + Fmt.hours(stats?.totalDwell ?? 0)
                     + (stats?.lastVisit.map { " · " + L("last %@", Fmt.shortDay($0)) } ?? ""))
                    .font(.toon(12, .bold)).foregroundStyle(Toon.muted)
            }
            Spacer(minLength: 0)
            Text("Name it")
                .font(.toon(13, .black)).foregroundStyle(Toon.ink)
                .padding(.horizontal, 14).frame(minHeight: 38)
                .toonCard(Toon.accent, radius: 19, shadow: 2)
        }
        .padding(14)
        .toonCard(Toon.cream, radius: 22, shadow: 0, dashed: true)
    }
}

struct PlaceDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let placeID: String

    @State private var place: Place?
    @State private var draft: Place?
    @State private var visits: [Visit] = []
    @State private var mergeCandidates: [Place] = []
    @State private var showMerge = false
    @State private var radiusText = ""
    @State private var confirmDelete = false
    @State private var loadedRevision: Int?

    var body: some View {
        Form {
            if let p = draft {
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(center: p.coordinate.cl, latitudinalMeters: max(500, p.radius * 5),
                                                                    longitudinalMeters: max(500, p.radius * 5)))) {
                        MapCircle(center: p.coordinate.cl, radius: p.radius).foregroundStyle(Toon.accent.opacity(0.15))
                            .stroke(Toon.ink, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                        ForEach(visits.prefix(200)) { v in
                            MapCircle(center: v.coordinate.cl, radius: 4).foregroundStyle(Toon.accent).stroke(Toon.ink, lineWidth: 1)
                        }
                    }
                    .frame(height: 200).listRowInsets(EdgeInsets())
                }
                Section {
                    LabeledContent("Name") { TextField("Name", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0.isEmpty ? nil : $0 })) }
                    PlaceCategoryPicker(selection: Binding(get: { draft?.category }, set: { draft?.category = $0 }),
                                        custom: Binding(get: { draft?.customCategory }, set: { draft?.customCategory = $0 }))
                    LabeledContent("Code") {
                        TextField("Code", text: Binding(get: { draft?.code ?? "" }, set: { draft?.code = $0.isEmpty ? nil : $0.uppercased() }),
                                  prompt: Text("IATA, station…"))
                            .capsKeyboard()
                    }
                    LabeledContent("Floor / unit") {
                        TextField("Floor / unit", text: Binding(get: { draft?.unit ?? "" }, set: { draft?.unit = $0.isEmpty ? nil : $0 }),
                                  prompt: Text("e.g. Floor 2, Suite 400"))
                    }
                    HStack {
                        Text("Radius")
                        Slider(value: Binding(get: { draft?.radius ?? 80 }, set: { draft?.radius = $0.rounded() }), in: 30...2000, step: 10)
                            .accessibilityLabel("Radius")
                            .accessibilityValue(Fmt.distance(p.radius))
                        Text(L("%lld m", Int(p.radius))).monospacedDigit().frame(width: 64, alignment: .trailing)
                    }
                    Toggle("Favorite", isOn: Binding(get: { draft?.favorite ?? false }, set: { draft?.favorite = $0 }))
                } header: { Text("Place").toonSectionText() }
                if let saved = place { PlaceBrandSection(place: saved, draft: p) }
                Section {
                    LabeledContent("Address") {
                        TextField("Address", text: Binding(get: { draft?.address ?? "" }, set: { draft?.address = $0.isEmpty ? nil : $0 }))
                            .textContentType(.fullStreetAddress)
                    }
                    LabeledContent("City") {
                        TextField("City", text: Binding(get: { draft?.city ?? "" }, set: { draft?.city = $0.isEmpty ? nil : $0 }))
                            .textContentType(.addressCity)
                    }
                    LabeledContent("Region / state") {
                        TextField("Region / state", text: Binding(get: { draft?.region ?? "" }, set: { draft?.region = $0.isEmpty ? nil : $0 }))
                            .textContentType(.addressState)
                    }
                    LabeledContent("Country") {
                        TextField("Country", text: Binding(get: { draft?.country ?? "" }, set: { draft?.country = $0.isEmpty ? nil : $0 }))
                            .textContentType(.countryName)
                    }
                } header: { Text("Location info").toonSectionText() }
                Section {
                    TextField("Notes", text: Binding(get: { draft?.notes ?? "" }, set: { draft?.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .accessibilityLabel("Notes")
                } header: { Text("Notes").toonSectionText() }
                if draft != place {
                    Section {
                        Button("Save changes") { if let d = draft { model.perform { try model.edit.updatePlace(d) } } }
                        Button("Discard", role: .cancel) { draft = place }
                    }
                }
                Section {
                    Button { showMerge = true } label: { Label("Merge into another place…", systemImage: "arrow.triangle.merge") }
                } footer: { Text("Use when the same real place was detected twice. All visits move; nothing is lost.").toonSectionText() }
                Section {
                    Button(role: .destructive) { confirmDelete = true } label: { Label("This isn't a real place", systemImage: "trash") }
                } footer: { Text(L("Deletes the place and its %lld visits; trips around them are joined.", visits.count)).toonSectionText() }

                Section {
                    ForEach(visits.prefix(100)) { v in
                        NavigationLink { DayView(day: Calendar.current.startOfDay(for: v.arrival), fixedDay: true) } label: {
                            HStack {
                                Text(Fmt.shortDay(v.arrival))
                                Spacer()
                                Text("\(Fmt.time(v.arrival))–\(v.departure.map { Fmt.time($0) } ?? L("now")) · \(Fmt.duration(v.duration()))")
                                    .font(.caption).foregroundStyle(Toon.muted).monospacedDigit()
                            }
                        }
                    }
                } header: { Text(L("%lld visits", visits.count)).toonSectionText() }
            } else {
                Text("This place no longer exists (it may have been merged or deleted).")
            }
        }
        .toonBackground()
        .navigationTitle(place?.displayName ?? L("Place"))
        .inlineTitle()
        .task(id: model.revision) {
            // .task also re-runs when a pushed screen (e.g. the category list) pops; keep unsaved edits then.
            guard loadedRevision != model.revision else { return }
            loadedRevision = model.revision
            load()
        }
        .confirmationDialog("Delete this place?", isPresented: $confirmDelete, titleVisibility: .visible) { // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
            Button(L("Delete place and its %lld visits", visits.count), role: .destructive) { // a11y-check:disable duplicate-button-label (each one is in a different sheet or screen)
                model.perform { try model.edit.deletePlace(placeID) }
                dismiss()
            }
        } message: { Text(L(PlaceDeletion.explanation)) }
        .sheet(isPresented: $showMerge) {
            NavigationStack {
                List(mergeCandidates) { c in
                    Button {
                        model.perform { try model.edit.mergePlaces(placeID, into: c.id) }
                        showMerge = false
                        dismiss()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(c.displayName)
                            if let p = place { Text(L("%@ away", Fmt.distance(Geo.distance(p.coordinate, c.coordinate)))).font(.caption).foregroundStyle(Toon.muted) }
                        }
                    }
                }
                .navigationTitle("Merge into…")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showMerge = false } } }
            }
        }
    }

    private func load() {
        place = try? model.store.place(placeID)
        if place?.mergedInto != nil || place?.deleted == true { place = nil }
        draft = place
        visits = (try? model.store.visits(atPlace: placeID)) ?? []
        if let p = place {
            mergeCandidates = ((try? model.store.places()) ?? []).filter { $0.id != p.id }
                .sorted { Geo.distance($0.coordinate, p.coordinate) < Geo.distance($1.coordinate, p.coordinate) }
                .prefix(40).map { $0 }
        }
    }
}

enum PlaceDeletion {
    static let explanation = "Use this for spots that were never real stops (GPS noise, places you don't recognise). "
        + "Visits there leave your diary and the trips before/after are joined. If it is the same place as another one, merge instead."
}

/// Form row that opens a grouped, searchable list of place categories (issue #56).
/// Categories already used by your places are listed first. "Other" can carry a custom type name.
struct PlaceCategoryPicker: View {
    @Binding var selection: PlaceCategory?
    @Binding var custom: String?

    var body: some View {
        NavigationLink {
            PlaceCategoryList(selection: $selection, custom: $custom)
        } label: {
            HStack {
                Text("Category")
                Spacer()
                if let c = selection { Image(systemName: c.symbol).foregroundStyle(Toon.accent) }
                Text(label).foregroundStyle(Toon.muted).toonLineLimit(1)
            }
        }
    }

    private var label: String {
        guard let c = selection else { return L("None") }
        if c == .other, let name = Place.cleanCustom(custom) { return name }
        return c.localizedLabel
    }
}

private struct PlaceCategoryList: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: PlaceCategory?
    @Binding var custom: String?
    @State private var query = ""
    @State private var newCustom = ""
    @State private var used: [PlaceCategory] = []
    @State private var customNames: [String] = []

    var body: some View {
        List {
            if query.isEmpty {
                Section { row(nil) }
                if !used.isEmpty {
                    Section { ForEach(used) { row($0) } } header: { Text("Your categories").toonSectionText() }
                }
            }
            ForEach(PlaceCategoryGroup.allCases) { g in
                let cats = g.categories.filter { $0.matches(query) || Self.matches($0.localizedLabel, query) || Self.matches(g.localizedLabel, query) }
                if !cats.isEmpty { Section(g.localizedLabel) { ForEach(cats) { row($0) } } }
            }
            customSection
        }
        .toonBackground()
        .searchable(text: $query, prompt: "Search categories")
        .navigationTitle("Category")
        .inlineTitle()
        .onAppear(perform: loadUsage)
    }

    /// Your own type names (stored as "Other" + name), plus a field to add one.
    @ViewBuilder private var customSection: some View {
        let names = customNames.filter { matchesQuery($0) }
        let typed = query.trimmingCharacters(in: .whitespaces)
        Section {
            ForEach(names, id: \.self) { customRow($0) }
            if query.isEmpty {
                HStack {
                    LabeledContent("New type") { TextField("New type", text: $newCustom, prompt: Text("e.g. Volunteering")) }
                        .submitLabel(.done)
                        .onSubmit { useCustom(newCustom) }
                    Button("Use") { useCustom(newCustom) }
                        .disabled(Place.cleanCustom(newCustom) == nil)
                }
            } else if !typed.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(typed) == .orderedSame }) {
                Button { useCustom(typed) } label: {
                    Label { Text("Use \u{201C}\(typed)\u{201D} as your own type").foregroundStyle(Toon.ink) } icon: {
                        Image(systemName: "plus.circle.fill").foregroundStyle(Toon.accent)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Your own types")
                .toonSectionText()
        } footer: {
            Group {
                if query.isEmpty { Text("Saved as \u{201C}Other\u{201D} with your name for it, so it exports and analyses like Other.") }
            }
            .toonSectionText()
        }
    }

    /// Search in the app language too (`PlaceCategory.matches` knows the English names and keywords).
    private static func matches(_ text: String, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func matchesQuery(_ name: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private func row(_ c: PlaceCategory?) -> some View {
        choiceRow(c?.localizedLabel ?? L("None"), symbol: c?.symbol ?? "circle.dashed",
                  selected: selection == c && (c != .other || Place.cleanCustom(custom) == nil)) {
            selection = c
            custom = nil
        }
    }

    private func customRow(_ name: String) -> some View {
        choiceRow(name, symbol: PlaceCategory.other.symbol,
                  selected: selection == .other && Place.cleanCustom(custom) == name) {
            selection = .other
            custom = name
        }
    }

    private func useCustom(_ text: String) {
        guard let name = Place.cleanCustom(text) else { return }
        selection = .other
        custom = name
        dismiss()
    }

    private func choiceRow(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                Label {
                    Text(title).foregroundStyle(Toon.ink)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(Toon.accent)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(Toon.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadUsage() {
        let places = (try? model.store.places()) ?? []
        var counts: [PlaceCategory: Int] = [:]
        var names: [String: Int] = [:]
        for p in places {
            if let c = p.category { counts[c, default: 0] += 1 }
            if p.category == .other, let n = Place.cleanCustom(p.customCategory) { names[n, default: 0] += 1 }
        }
        // a name chosen but not saved yet (e.g. while creating a place) is still offered
        if selection == .other, let n = Place.cleanCustom(custom), names[n] == nil { names[n] = 0 }
        used = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedLabel < $1.key.localizedLabel }.prefix(5).map(\.key)
        customNames = names.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }
}
