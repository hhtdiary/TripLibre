import SwiftUI
import HHTCore

// Optional chain / brand groups for places (issue #123). A brand only adds its places up: each place keeps its own
// name, location and visits, and can leave the brand again at any time. Suggestions come from the user's own places,
// matched on this iPhone; nothing is grouped until the user says so.

/// "Keep separate" answers, so a declined suggestion is not offered again for the same place.
enum PlaceGroupDeclines {
    private static let key = "placeGroupDeclined"

    static func contains(placeID: String, _ s: PlaceGrouping.Suggestion) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(entry(placeID, s))
    }

    static func add(placeID: String, _ s: PlaceGrouping.Suggestion) {
        var all = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !all.contains(entry(placeID, s)) else { return }
        all.append(entry(placeID, s))
        UserDefaults.standard.set(Array(all.suffix(500)), forKey: key)
    }

    private static func entry(_ placeID: String, _ s: PlaceGrouping.Suggestion) -> String { placeID + "|" + s.id }
}

/// A nonblocking "Group under McDonald's?" prompt with its two answers.
struct GroupSuggestionRow: View {
    let suggestion: PlaceGrouping.Suggestion
    /// The user already chose to group (while creating a place, before it is saved).
    var chosen = false
    let onGroup: () -> Void
    let onKeep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chosen ? L("Will be grouped under %@", suggestion.brand) : L("Group under %@?", suggestion.brand))
                        .font(.body.weight(.semibold)).foregroundStyle(Toon.ink)
                    Text(detail).font(.caption).foregroundStyle(Toon.muted).toonLineLimit(2)
                }
            } icon: {
                Image(systemName: chosen ? "checkmark.circle.fill" : "square.stack.3d.up").foregroundStyle(Toon.accent)
            }
            ToonFlow(spacing: 8) {
                if !chosen {
                    Button(L("Group with brand"), action: onGroup)
                        .buttonStyle(ToonButtonStyle(fill: Toon.accent, height: 34, fontSize: 13, shadow: 2))
                }
                Button(L("Keep separate"), action: onKeep)
                    .buttonStyle(ToonButtonStyle(height: 34, fontSize: 13, shadow: 2))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chosen ? L("Will be grouped under %@", suggestion.brand) : L("Group under %@?", suggestion.brand))
    }

    private var detail: String {
        let names = suggestion.places.prefix(3).map(\.displayName).joined(separator: ", ")
        let more = suggestion.places.count > 3 ? ", …" : ""
        return names.isEmpty ? L("Nothing is merged; each place keeps its own visits.") : L("Similar: %@", names + more)
    }
}

/// A brand as a sticker in the Places grid: its total over all its places.
struct PlaceGroupTile: View {
    let group: PlaceGroup
    let places: [Place]
    let stats: TravelStore.PlaceStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let category = commonCategory
            ToonChip(symbol: category?.symbol ?? "square.stack.3d.up", color: category?.toonColor ?? Toon.paper, size: 52,
                     label: category?.localizedLabel)
            Text(group.name)
                .font(.toon(18, .bold)).foregroundStyle(Toon.ink)
                .toonLineLimit(2).multilineTextAlignment(.leading)
            Text(L("%lld places", places.count) + " · " + L("%lld visits", stats?.visitCount ?? 0) + "\n" + Fmt.hours(stats?.totalDwell ?? 0))
                .font(.toon(12, .bold)).foregroundStyle(Toon.muted)
                .toonLineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .padding(14)
        .toonCard(radius: 22, shadow: 4)
        // a second card peeking out behind: several places in one
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Toon.paper)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Toon.ink, lineWidth: 2))
            .offset(x: 5, y: 5))
        .accessibilityElement(children: .combine)
        .accessibilityHint(L("Brand"))
    }

    /// The category all its places share, if they do.
    private var commonCategory: PlaceCategory? {
        let cats = Set(places.map(\.category))
        return cats.count == 1 ? cats.first ?? nil : nil
    }
}

/// The "Brand" section of a place: the brand it is in, or suggestions and a menu to put it in one.
struct PlaceBrandSection: View {
    @EnvironmentObject var model: AppModel
    let place: Place
    /// The name as being edited: suggestions follow it, and grouping saves it first.
    let draft: Place
    @State private var groups: [PlaceGroup] = []
    @State private var suggestions: [PlaceGrouping.Suggestion] = []
    @State private var declined: Set<String> = []
    @State private var newBrand: String?

    var body: some View {
        Section {
            if let gid = place.groupID, let g = groups.first(where: { $0.id == gid }) {
                NavigationLink { PlaceGroupDetailView(groupID: g.id) } label: {
                    LabeledContent(L("Brand"), value: g.name)
                }
                Button(role: .destructive) {
                    let id = place.id
                    model.perform { try model.edit.setPlaceGroup(id, groupID: nil) }
                } label: { Label(L("Remove from brand"), systemImage: "square.stack.3d.up.slash") }
            } else {
                ForEach(suggestions.filter { !declined.contains($0.id) }) { s in
                    GroupSuggestionRow(suggestion: s, onGroup: { group(s.choice) }, onKeep: {
                        PlaceGroupDeclines.add(placeID: place.id, s)
                        declined.insert(s.id)
                    })
                }
                Menu {
                    ForEach(groups) { g in Button(g.name) { group(.join(groupID: g.id)) } }
                    Button { newBrand = PlaceGrouping.brandName(draft.name ?? "") } label: { Label(L("New brand…"), systemImage: "plus") }
                } label: {
                    Label(L("Add to a brand…"), systemImage: "square.stack.3d.up")
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) // the whole row opens the menu
                }
                // on the row, not the section: a section hands its modifiers to every row in it
                .toonDialog(L("New brand"), isPresented: Binding(get: { newBrand != nil }, set: { if !$0 { newBrand = nil } }),
                            symbol: "square.stack.3d.up", color: Toon.lime,
                            action: ToonDialogAction(title: L("Create"), fill: Toon.lime, disabled: Place.cleanCustom(newBrand) == nil) {
                                [name = Place.cleanCustom(newBrand)] in
                                if let name { group(.create(name: name, placeIDs: [])) }
                            }) {
                    ToonDialogField(label: L("Brand name"), text: Binding(get: { newBrand ?? "" }, set: { newBrand = $0 }))
                }
            }
        } header: { Text(L("Brand")).toonSectionText() } footer: {
            Text(L("Group places of one chain to see their total. Nothing is merged; each place keeps its own visits."))
                .toonSectionText()
        }
        .task(id: "\(model.revision)|\(draft.name ?? "")") { load() }
    }

    /// Save the edited name with the grouping, in one go, so neither is lost.
    private func group(_ choice: PlaceGroupChoice) {
        let id = place.id, changed = draft != place ? draft : nil
        model.perform {
            if let changed { try model.edit.updatePlace(changed) }
            try model.edit.groupPlace(id, choice)
        }
    }

    private func load() {
        groups = (try? model.store.placeGroups()) ?? []
        let name = draft.name ?? ""
        suggestions = place.groupID == nil && !name.isEmpty
            ? ((try? model.store.groupingSuggestions(forName: name, placeID: place.id)) ?? []) : []
        declined = Set(suggestions.filter { PlaceGroupDeclines.contains(placeID: place.id, $0) }.map(\.id))
    }
}

/// A brand: its total, each of its places with their own totals, and the controls to rename, regroup or split it.
struct PlaceGroupDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let groupID: String

    @State private var group: PlaceGroup?
    @State private var name = ""
    @State private var places: [Place] = []
    @State private var stats: [String: TravelStore.PlaceStats] = [:]
    @State private var total: TravelStore.PlaceStats?
    @State private var others: [Place] = []
    @State private var showAdd = false
    @State private var confirmSplit = false

    var body: some View {
        Form {
            if let g = group {
                Section {
                    LabeledContent("Visits", value: (total?.visitCount ?? 0).formatted())
                    LabeledContent("Time", value: Fmt.duration(total?.totalDwell ?? 0))
                    if let last = total?.lastVisit { LabeledContent("Recent", value: Fmt.shortDay(last)) }
                } header: { Text(L("%lld places", places.count)).toonSectionText() }
                Section {
                    LabeledContent(L("Brand name")) {
                        TextField(L("Brand name"), text: $name).accessibilityLabel(L("Brand name"))
                    }
                    if Place.cleanCustom(name) != nil, Place.cleanCustom(name) != g.name {
                        Button("Save") {
                            let n = name
                            model.perform { try model.edit.renamePlaceGroup(groupID, name: n) }
                        }
                    }
                }
                Section {
                    ForEach(places) { p in
                        NavigationLink { PlaceDetailView(placeID: p.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).foregroundStyle(Toon.ink)
                                Text(L("%lld visits", stats[p.id]?.visitCount ?? 0) + " · " + Fmt.duration(stats[p.id]?.totalDwell ?? 0))
                                    .font(.caption).foregroundStyle(Toon.muted)
                            }
                        }
                        .swipeActions { removeButton(p) }
                        .contextMenu { removeButton(p) } // a11y-check:disable sheet-focus-return (iOS puts VoiceOver focus back on the trigger when it closes)
                    }
                    Button { showAdd = true } label: { Label(L("Add a place…"), systemImage: "plus") }
                } header: { Text(L("Places in this brand")).toonSectionText() }
                Section {
                    Button(role: .destructive) { confirmSplit = true } label: {
                        Label(L("Split into separate places"), systemImage: "square.stack.3d.up.slash")
                    }
                } footer: {
                    Text(L("Each place keeps its own name, location and visits. Grouping only adds them up here.")).toonSectionText()
                }
            } else {
                Text(L("This brand no longer exists."))
            }
        }
        .toonBackground()
        .navigationTitle(group?.name ?? L("Brand"))
        .inlineTitle()
        .task(id: model.revision) { load() }
        .toonDialog(L("Split %@ into separate places?", group?.name ?? ""), isPresented: $confirmSplit,
                    symbol: "square.stack.3d.up.slash",
                    message: L("Each place keeps its own name, location and visits. Grouping only adds them up here."),
                    action: ToonDialogAction(title: L("Split into separate places")) {
                        model.perform { try model.edit.ungroup(groupID) }
                        dismiss()
                    }, cancel: L("Keep it"))
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                List(others) { p in
                    Button {
                        model.perform { try model.edit.groupPlace(p.id, .join(groupID: groupID)) }
                        showAdd = false
                    } label: {
                        VStack(alignment: .leading) {
                            Text(p.displayName).foregroundStyle(Toon.ink)
                            if let detail = p.recallDetail { Text(detail).font(.caption).foregroundStyle(Toon.muted) }
                        }
                    }
                }
                .navigationTitle(L("Add a place…"))
                .inlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showAdd = false } } } // a11y-check:disable duplicate-button-label (each one is in a different sheet or screen)
            }
        }
    }

    private func removeButton(_ p: Place) -> some View {
        Button(role: .destructive) {
            model.perform { try model.edit.setPlaceGroup(p.id, groupID: nil) }
        } label: { Label(L("Remove from brand"), systemImage: "square.stack.3d.up.slash") }
    }

    private func load() {
        group = try? model.store.placeGroup(groupID)
        if group?.deleted == true { group = nil }
        name = group?.name ?? ""
        places = (try? model.store.places(inGroup: groupID)) ?? []
        stats = (try? model.store.placeStats()) ?? [:]
        total = (try? model.store.placeGroupStats())?[groupID]
        // the places most like this brand first, then by name
        let brand = group?.name ?? ""
        let candidates = ((try? model.store.places()) ?? []).filter { $0.groupID != groupID && $0.isNamed }
        var score: [String: Double] = [:]
        for p in candidates { score[p.id] = PlaceGrouping.matchScore(brand, p.name ?? "") }
        others = candidates.sorted { a, b in
            let sa = score[a.id] ?? 0, sb = score[b.id] ?? 0
            if sa != sb { return sa > sb }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }
}
