import Foundation

/// How a place should join a chain / brand group (issue #123).
public enum PlaceGroupChoice: Equatable, Hashable, Sendable {
    /// Put the place in an existing group.
    case join(groupID: String)
    /// Make a new group called `name` holding the place and the (ungrouped) places in `placeIDs`.
    case create(name: String, placeIDs: [String])
}

/// On-device suggestions for grouping places of one chain or brand (issue #123): "McDonald's – Walnut St" and
/// "McDonald's – Center City" are two places of "McDonald's".
///
/// Names are normalized here (case, accents, apostrophes, punctuation, a branch or store-number suffix) and compared by
/// edit distance against the user's own saved places and groups only: no POI service, no network. This type only
/// suggests; it never groups or merges anything. Similar names are not proof of one brand, so the user always decides.
public enum PlaceGrouping {
    /// Two names at least this similar (0…1, after normalization) are offered for grouping.
    public static let threshold = 0.85
    /// Names shorter than this (in letters and digits) must match exactly: "CVS" is not "CVX".
    public static let exactBelow = 5
    /// At most this many suggestions are offered for one name.
    public static let defaultLimit = 3

    public struct Suggestion: Identifiable, Equatable, Sendable {
        /// The group's name, or the brand a new group would be called.
        public var brand: String
        /// The existing group to join; nil when the suggestion is to create one.
        public var groupID: String?
        /// The matching places: the group's members, or the ungrouped places a new group would hold with this one.
        public var places: [Place]
        /// How similar the best-matching name is (0…1).
        public var score: Double

        public var id: String { groupID ?? "new:" + PlaceGrouping.key(brand) }
        public var choice: PlaceGroupChoice {
            groupID.map { .join(groupID: $0) } ?? .create(name: brand, placeIDs: places.map(\.id))
        }
    }

    // MARK: - Names

    /// Separators that start a branch / location suffix: "McDonald's – Walnut St", "Starbucks (Penn)", "CVS #1234".
    private static let separators = [" – ", " — ", " - ", " | ", " @ ", " / ", ", ", " (", "#", "（"]
    /// Trailing words that only number or label a branch.
    private static let branchWords: Set<String> = ["store", "branch", "location", "no", "no.", "nr", "nr.", "unit", "shop"]

    /// The brand part of a place name, as the user wrote it: "McDonald's – Walnut St" → "McDonald's",
    /// "Starbucks 1234" → "Starbucks". The whole name if nothing looks like a branch suffix.
    public static func brandName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in separators {
            if let r = s.range(of: sep), r.lowerBound > s.startIndex {
                let head = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { s = head }
            }
        }
        var words = s.split(separator: " ").map(String.init)
        while words.count > 1, let last = words.last,
              last.allSatisfy({ $0.isNumber || $0 == "#" }) || branchWords.contains(last.lowercased()) {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }

    /// The normalized key two names are compared by: the brand part, lowercased, without accents, apostrophes,
    /// punctuation or a leading "the". "McDonald’s – Walnut St" and "mcdonalds" give the same key.
    public static func key(_ name: String) -> String {
        var s = brandName(name).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        s = s.lowercased()
        for a in ["'", "’", "‘", "`", "´"] { s = s.replacingOccurrences(of: a, with: "") }
        s = s.replacingOccurrences(of: "&", with: " and ")
        s = String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        var words = s.split(separator: " ").map(String.init)
        if words.count > 1, words.first == "the" { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// Similarity of two names (0…1) by edit distance on their keys, spaces ignored. Short names must match exactly.
    public static func similarity(_ a: String, _ b: String) -> Double {
        let ka = Array(key(a).replacingOccurrences(of: " ", with: "")), kb = Array(key(b).replacingOccurrences(of: " ", with: ""))
        guard !ka.isEmpty, !kb.isEmpty else { return 0 }
        if ka == kb { return 1 }
        if min(ka.count, kb.count) < exactBelow { return 0 }
        return 1 - Double(levenshtein(ka, kb)) / Double(max(ka.count, kb.count))
    }

    /// Score of a word-prefix match: "Starbucks 34th St" begins with the brand "Starbucks".
    public static let prefixScore = 0.9

    /// How well two names match (0…1): their similarity, or `prefixScore` when one key is the other's leading words
    /// and that shorter key is long enough not to be a common word ("Home" does not make "Home Depot" a match).
    public static func matchScore(_ a: String, _ b: String) -> Double {
        let sim = similarity(a, b)
        let ka = key(a), kb = key(b)
        let (short, long) = ka.count <= kb.count ? (ka, kb) : (kb, ka)
        guard short.replacingOccurrences(of: " ", with: "").count >= exactBelow, long.hasPrefix(short + " ") else { return sim }
        return max(sim, prefixScore)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count), cur = prev
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }

    // MARK: - Suggestions

    /// Places that are someone's home and the like are not chains: never offered.
    private static func isPersonal(_ p: Place) -> Bool { p.category == .home || p.category == .friendFamily }

    /// Groups (and ungrouped places) whose names are similar to `name`, best first. `placeID` is the place being named,
    /// if it exists already (it is never offered to itself, and a group it is in is not offered again). Only the given
    /// places and groups are read; nothing is changed.
    public static func suggestions(forName name: String, placeID: String? = nil, places: [Place], groups: [PlaceGroup],
                                   limit: Int = defaultLimit) -> [Suggestion] {
        guard key(name).replacingOccurrences(of: " ", with: "").count >= 2 else { return [] }
        let active = places.filter { !$0.deleted && $0.mergedInto == nil && $0.id != placeID }
        let liveGroups = groups.filter { !$0.deleted }
        let groupIDs = Set(liveGroups.map(\.id))
        let currentGroup = places.first { $0.id == placeID }?.groupID.flatMap { groupIDs.contains($0) ? $0 : nil }
        var out: [Suggestion] = []

        for g in liveGroups where g.id != currentGroup {
            let members = active.filter { $0.groupID == g.id }
            let score = ([g.name] + members.compactMap(\.name)).map { matchScore(name, $0) }.max() ?? 0
            if score >= threshold { out.append(Suggestion(brand: g.name, groupID: g.id, places: members, score: score)) }
        }
        if currentGroup == nil {
            let ungrouped = active.filter { p in
                guard p.isNamed, !isPersonal(p) else { return false }
                guard let g = p.groupID else { return true }
                return !groupIDs.contains(g)   // its group is gone: it counts as ungrouped
            }
            var matches: [(place: Place, score: Double)] = []
            for p in ungrouped {
                let score = matchScore(name, p.name ?? "")
                if score >= threshold { matches.append((p, score)) }
            }
            matches.sort { a, b in a.score != b.score ? a.score > b.score : a.place.id < b.place.id }
            if let best = matches.first {
                // the shorter brand part names the group: "McDonald's", not "McDonalds University City"
                let theirs = brandName(best.place.name ?? name), ours = brandName(name)
                let brand = key(ours).count < key(theirs).count ? ours : theirs
                out.append(Suggestion(brand: brand, groupID: nil, places: matches.map { $0.place }, score: best.score))
            }
        }
        return Array(out.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            if (a.groupID != nil) != (b.groupID != nil) { return a.groupID != nil }
            return a.brand.localizedCaseInsensitiveCompare(b.brand) == .orderedAscending
        }.prefix(max(0, limit)))
    }
}
