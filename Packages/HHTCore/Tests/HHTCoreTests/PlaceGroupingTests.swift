import Foundation
import Testing
@testable import HHTCore

/// Optional chain / brand groups for places, with branch-level control (issue #123).
@Suite struct PlaceGroupingTests {
    // MARK: - Names

    @Test func brandNameDropsBranchSuffixes() {
        #expect(PlaceGrouping.brandName("McDonald's – Walnut St") == "McDonald's")
        #expect(PlaceGrouping.brandName("McDonald's - University City") == "McDonald's")
        #expect(PlaceGrouping.brandName("Starbucks (Penn campus)") == "Starbucks")
        #expect(PlaceGrouping.brandName("CVS #1234") == "CVS")
        #expect(PlaceGrouping.brandName("Starbucks 1234") == "Starbucks")
        #expect(PlaceGrouping.brandName("Wawa Store 8012") == "Wawa")
        #expect(PlaceGrouping.brandName("Chick-fil-A") == "Chick-fil-A")      // hyphens inside a name stay
        #expect(PlaceGrouping.brandName("7 Eleven") == "7 Eleven")            // a name is never emptied
    }

    @Test func keyNormalizesCaseAccentsAndPunctuation() {
        #expect(PlaceGrouping.key("McDonald’s – Walnut St") == "mcdonalds")
        #expect(PlaceGrouping.key("MCDONALDS") == "mcdonalds")
        #expect(PlaceGrouping.key("Café Lutèce") == "cafe lutece")
        #expect(PlaceGrouping.key("The Home Depot") == "home depot")
        #expect(PlaceGrouping.key("Barnes & Noble") == "barnes and noble")
    }

    @Test func similarityToleratesSmallDifferencesButNotShortNames() {
        #expect(PlaceGrouping.similarity("Mc Donalds", "McDonald's") == 1)
        #expect(PlaceGrouping.similarity("Starbuck", "Starbucks – 34th St") >= PlaceGrouping.threshold)
        #expect(PlaceGrouping.similarity("CVS", "CVS #12") == 1)
        #expect(PlaceGrouping.similarity("CVS", "CVX") == 0)                  // short: exact only
        #expect(PlaceGrouping.similarity("Home Depot", "Home") < PlaceGrouping.threshold)
        #expect(PlaceGrouping.similarity("Target", "Tarzan's") < PlaceGrouping.threshold)
        #expect(PlaceGrouping.matchScore("Starbucks 34th St", "Starbucks") == PlaceGrouping.prefixScore)
        #expect(PlaceGrouping.matchScore("Home Depot", "Home") < PlaceGrouping.threshold)   // too short to be a brand
        #expect(PlaceGrouping.matchScore("Targetville", "Target") < PlaceGrouping.threshold) // whole words only
    }

    // MARK: - Suggestions

    private func place(_ id: String, _ name: String, group: String? = nil, category: PlaceCategory? = nil) -> Place {
        Place(id: id, name: name, coordinate: Philly.home, category: category, source: .manual, groupID: group)
    }

    @Test func suggestsCreatingABrandFromSimilarSavedPlaces() {
        let places = [place("a", "McDonald's – Center City"), place("b", "Mcdonalds University City"), place("c", "Wawa")]
        let s = PlaceGrouping.suggestions(forName: "McDonald's – Walnut St", places: places, groups: [])
        #expect(s.count == 1)
        #expect(s.first?.brand == "McDonald's")
        #expect(s.first?.groupID == nil)
        #expect(s.first?.places.map(\.id) == ["a", "b"])   // "Mcdonalds University City" by its leading word
        #expect(s.first?.choice == .create(name: "McDonald's", placeIDs: ["a", "b"]))
    }

    @Test func suggestsAnExistingGroupByItsNameOrMembers() {
        let g = PlaceGroup(id: "g", name: "Starbucks")
        let places = [place("a", "Starbucks – Penn", group: "g"), place("b", "SB Rittenhouse", group: "g")]
        let s = PlaceGrouping.suggestions(forName: "starbucks 34th", places: places, groups: [g])
        #expect(s.map(\.groupID) == ["g"])
        #expect(s.first?.choice == .join(groupID: "g"))
        // matched through a member's name when the group was renamed to something else
        let renamed = PlaceGroup(id: "g", name: "Coffee chain")
        #expect(PlaceGrouping.suggestions(forName: "Starbucks", places: places, groups: [renamed]).first?.groupID == "g")
    }

    @Test func neverSuggestsUnrelatedPersonalOrOwnPlaces() {
        let places = [place("h", "Home", category: .home), place("x", "Target"), place("self", "Target – South St")]
        #expect(PlaceGrouping.suggestions(forName: "Home", places: places, groups: []).isEmpty)
        #expect(PlaceGrouping.suggestions(forName: "Tarzan's", places: places, groups: []).isEmpty)
        let own = PlaceGrouping.suggestions(forName: "Target – South St", placeID: "self", places: places, groups: [])
        #expect(own.first?.places.map(\.id) == ["x"])
    }

    @Test func aGroupedPlaceIsNotOfferedItsOwnGroupAgain() {
        let g = PlaceGroup(id: "g", name: "Wawa")
        let places = [place("a", "Wawa – Chestnut", group: "g"), place("b", "Wawa – Market", group: "g"), place("c", "Wawa Spruce")]
        #expect(PlaceGrouping.suggestions(forName: "Wawa – Chestnut", placeID: "a", places: places, groups: [g]).isEmpty)
    }

    // MARK: - Store and edits

    /// The issue's example: two McDonald's branches, 25 and 40 minutes.
    private func seeded() throws -> (TravelStore, EditService) {
        let store = try TravelStore.inMemory()
        try store.upsertPlace(Place(id: "cc", name: "McDonald's – Center City", coordinate: Philly.home, category: .restaurant, source: .manual))
        try store.upsertPlace(Place(id: "uc", name: "McDonald's – University City", coordinate: Philly.penn, category: .restaurant,
                                    source: .manual))
        try store.upsertPlace(Place(id: "wawa", name: "Wawa", coordinate: Philly.grocery, source: .manual))
        try store.upsertVisit(Visit(id: "v1", placeID: "cc", arrival: Trajectory.date("2026-10-01 12:00"),
                                    departure: Trajectory.date("2026-10-01 12:25"), coordinate: Philly.home))
        try store.upsertVisit(Visit(id: "v2", placeID: "uc", arrival: Trajectory.date("2026-10-02 12:00"),
                                    departure: Trajectory.date("2026-10-02 12:40"), coordinate: Philly.penn))
        try store.upsertVisit(Visit(id: "v3", placeID: "wawa", arrival: Trajectory.date("2026-10-02 18:00"),
                                    departure: Trajectory.date("2026-10-02 18:10"), coordinate: Philly.grocery))
        return (store, EditService(store: store))
    }

    @Test func existingPlacesStaySeparateUntilTheUserGroupsThem() throws {
        let (store, _) = try seeded()
        #expect(try store.places().allSatisfy { $0.groupID == nil })
        #expect(try store.placeGroups().isEmpty)
        #expect(try store.placeGroupStats().isEmpty)
        // suggesting changes nothing
        let s = try store.groupingSuggestions(forName: "McDonald's – Walnut St")
        #expect(s.first?.places.map(\.id).sorted() == ["cc", "uc"])
        #expect(try store.places().allSatisfy { $0.groupID == nil })
    }

    @Test func brandTotalsAddUpBranchesWithoutTouchingVisits() throws {
        let (store, edit) = try seeded()
        let before = try ["v1", "v2", "v3"].map { try #require(try store.visit($0)) }
        let g = try edit.createPlaceGroup(name: "McDonald's", placeIDs: ["cc", "uc"])
        let total = try #require(try store.placeGroupStats()[g.id])
        #expect(total.visitCount == 2)
        #expect(total.totalDwell == 65 * 60)
        // branch-level records are untouched: same visits, same places, own stats
        #expect(try ["v1", "v2", "v3"].map { try #require(try store.visit($0)) } == before)
        #expect(try store.placeStats()["cc"]?.totalDwell == 25 * 60)
        #expect(try store.placeStats()["uc"]?.totalDwell == 40 * 60)
        #expect(try store.place("cc")?.name == "McDonald's – Center City")
        #expect(try store.places().count == 3)                               // nothing merged
        #expect(try store.places(inGroup: g.id).map(\.id) == ["cc", "uc"])
    }

    @Test func groupingIsReversible() throws {
        let (store, edit) = try seeded()
        let g = try edit.createPlaceGroup(name: "McDonald's", placeIDs: ["cc", "uc"])
        try edit.setPlaceGroup("uc", groupID: nil)                            // split one branch off
        #expect(try store.placeGroupStats()[g.id]?.visitCount == 1)
        #expect(try store.place("uc")?.groupID == nil)
        try edit.groupPlace("uc", .join(groupID: g.id))                       // and back
        #expect(try store.placeGroupStats()[g.id]?.visitCount == 2)
        try edit.renamePlaceGroup(g.id, name: "  McD  ")
        #expect(try store.placeGroup(g.id)?.name == "McD")
        try edit.ungroup(g.id)                                                 // split them all
        #expect(try store.places().allSatisfy { $0.groupID == nil })
        #expect(try store.placeGroups().isEmpty)
        #expect(try store.placeStats()["cc"]?.visitCount == 1)
        let log = try store.auditLog(entityID: "cc")
        #expect(log.contains { $0.action == "group" && $0.field == "group_id" })
        #expect(log.contains { $0.action == "ungroup" })
    }

    @Test func anEmptiedGroupIsRemoved() throws {
        let (store, edit) = try seeded()
        let g = try edit.createPlaceGroup(name: "Wawa", placeIDs: ["wawa"])
        try edit.setPlaceGroup("wawa", groupID: nil)
        #expect(try store.placeGroup(g.id)?.deleted == true)
        #expect(throws: EditError.self) { try edit.groupPlace("cc", .join(groupID: g.id)) }
        #expect(throws: EditError.self) { try edit.createPlaceGroup(name: "   ", placeIDs: ["cc"]) }
    }

    @Test func deletingOrMergingTheLastBranchRemovesTheGroup() throws {
        let (store, edit) = try seeded()
        let g = try edit.createPlaceGroup(name: "McDonald's", placeIDs: ["cc", "uc"])
        try edit.mergePlaces("uc", into: "cc")
        #expect(try store.placeGroupStats()[g.id]?.visitCount == 2)           // its visits moved to a branch still in it
        try edit.deletePlace("cc")
        #expect(try store.placeGroup(g.id)?.deleted == true)
    }

    @Test func createPlaceCanJoinOrStartAGroup() throws {
        let (store, edit) = try seeded()
        try store.upsertVisit(Visit(id: "v4", arrival: Trajectory.date("2026-10-03 12:00"),
                                    departure: Trajectory.date("2026-10-03 12:30"), coordinate: Philly.restaurant))
        let s = try #require(try store.groupingSuggestions(forName: "McDonald's – Walnut St").first)
        let p = try edit.createPlace(forVisit: "v4", name: "McDonald's – Walnut St", category: .restaurant, group: s.choice)
        let gid = try #require(p.groupID)
        #expect(try store.placeGroup(gid)?.name == "McDonald's")
        #expect(try store.placeGroupStats()[gid]?.visitCount == 3)
        #expect(try store.places(inGroup: gid).count == 3)
        // the next branch is offered the group
        #expect(try store.groupingSuggestions(forName: "McDonalds – Old City").first?.groupID == gid)
        // a separate place stays separate
        try store.upsertVisit(Visit(id: "v5", arrival: Trajectory.date("2026-10-04 12:00"),
                                    departure: Trajectory.date("2026-10-04 12:30"), coordinate: Philly.station30th))
        #expect(try edit.createPlace(forVisit: "v5", name: "McDonald's – 30th St", category: .restaurant).groupID == nil)
    }

    @Test func groupedPlacesAreKeptAndRecalled() throws {
        let store = try TravelStore.inMemory()
        let edit = EditService(store: store)
        try store.upsertPlace(Place(id: "auto", coordinate: Philly.home, source: .inferred))
        try edit.createPlaceGroup(name: "Brand", placeIDs: ["auto"])
        try store.pruneOrphanPlaces()
        #expect(try store.place("auto") != nil)
        #expect(try store.recallCandidates(near: Philly.home).map(\.id) == ["auto"])
    }

    // MARK: - Export and upgrade

    @Test func exportsCarryTheGroupNextToEachBranch() throws {
        let (store, edit) = try seeded()
        let g = try edit.createPlaceGroup(name: "McDonald's", placeIDs: ["cc", "uc"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hht-groups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = try Exporter(store: store).exportBundle(to: dir)

        let places = CSV.parseRecords(try String(contentsOf: folder.appendingPathComponent("places.csv"), encoding: .utf8))
        #expect(places.count == 3)
        #expect(places.first { $0["place_id"] == "cc" }?["group_id"] == g.id)
        #expect(places.first { $0["place_id"] == "cc" }?["group_name"] == "McDonald's")
        #expect((places.first { $0["place_id"] == "wawa" }?["group_id"] ?? "") == "")
        let visits = CSV.parseRecords(try String(contentsOf: folder.appendingPathComponent("visits.csv"), encoding: .utf8))
        #expect(visits.count == 3)                                             // one row per visit, never merged
        let mins = visits.filter { $0["place_group_id"] == g.id }.compactMap { Double($0["duration_min"] ?? "") }
        #expect(mins.reduce(0, +) == 65)
        // existing columns keep their place; the new ones come last
        let header = try String(contentsOf: folder.appendingPathComponent("places.csv"), encoding: .utf8)
            .components(separatedBy: "\n").first ?? ""
        #expect(header.hasPrefix("place_id,name,category,"))
        #expect(header.hasSuffix("group_id,group_name"))

        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("data.json"))) as? [String: Any]
        #expect((json?["place_groups"] as? [[String: Any]])?.count == 1)
        let geo = try String(contentsOf: folder.appendingPathComponent("places.geojson"), encoding: .utf8)
        #expect(geo.contains("\"group_name\" : \"McDonald's\""))
        // the analysis view names the group too
        #expect(try store.db.query("SELECT COUNT(*) AS n FROM v_visits WHERE place_group_id = ?", g.id).first?.int("n") == 2)
    }

    /// A v9 database upgrades with every place ungrouped and its visits as they were.
    @Test func upgradesV9Database() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("hht-v9-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        do {
            let db = try SQLiteConnection(path: path)
            for v in 0..<9 { try db.execute(Schema.migrations[v]); try db.setUserVersion(v + 1) }
            try db.run("""
                INSERT INTO places(id, name, lat, lon, radius_m, favorite, source, created_at, updated_at)
                VALUES ('p', 'Starbucks – Penn', 39.95, -75.19, 80, 0, 'manual', 0, 0)
                """)
            try db.run("""
                INSERT INTO visits(id, place_id, arrival_ts, departure_ts, lat, lon, source, created_at, updated_at)
                VALUES ('v', 'p', 0, 600, 39.95, -75.19, 'inferred', 0, 0)
                """)
        }
        let store = try TravelStore(path: path)
        #expect(store.schemaVersion == Schema.migrations.count)
        #expect(try store.place("p")?.groupID == nil)
        #expect(try store.placeGroups().isEmpty)
        #expect(try store.placeStats()["p"]?.totalDwell == 600)
        #expect(try store.db.query("SELECT place_name FROM v_visits").first?.string("place_name") == "Starbucks – Penn")
    }
}
