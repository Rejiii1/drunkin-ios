import Foundation

/// The Log tab's rules (the web app's Log.jsx and QuickPour.jsx): nights,
/// filters, search, and what the drink picker offers first.
enum PourLog {
    /// A night runs until 4 in the morning, so a 1 AM pour belongs to the evening before.
    static let nightEndsHour = 4

    static func night(_ d: Date, _ cal: Calendar = .current) -> Date {
        let day = cal.startOfDay(for: d)
        guard cal.component(.hour, from: d) < nightEndsHour else { return day }
        return cal.date(byAdding: .day, value: -1, to: day) ?? day
    }

    struct Night: Identifiable, Equatable {
        var day: Date
        var pours: [PourValue]
        var id: Date { day }
    }

    /// Nights newest first, each with its latest pour first.
    static func nights(_ pours: [PourValue], _ cal: Calendar = .current) -> [Night] {
        Dictionary(grouping: pours) { night($0.pouredAt, cal) }
            .map { Night(day: $0.key, pours: $0.value.sorted { $0.pouredAt > $1.pouredAt }) }
            .sorted { $0.day > $1.day }
    }

    static func title(_ night: Date, now: Date = Date(), _ cal: Calendar = .current) -> String {
        let tonight = self.night(now, cal)
        if night == tonight { return "Tonight" }
        if night == cal.date(byAdding: .day, value: -1, to: tonight) { return "Yesterday" }
        let sameYear = cal.component(.year, from: night) == cal.component(.year, from: tonight)
        let style = Date.FormatStyle.dateTime.weekday(.wide).month().day()
        return night.formatted(sameYear ? style : style.year())
    }

    enum Filter: Hashable {
        case mine, person(String), rated, unrated, top, notes
    }

    /// The chips over the log. "Mine" and names only show once you've poured for someone.
    static func filters(_ data: BarData) -> [(filter: Filter, label: String)] {
        var ids: [String] = []
        for p in data.pours { if let id = p.personID, !ids.contains(id) { ids.append(id) } }
        let people = ids.compactMap { id in data.people.first { $0.id == id }.map { (Filter.person(id), $0.name) } }
        var out: [(filter: Filter, label: String)] = []
        if !people.isEmpty { out.append((.mine, "Mine")) }
        for (f, name) in people { out.append((f, name)) }
        out.append((.rated, "Rated"))
        out.append((.top, "8 and up"))
        out.append((.notes, "With notes"))
        out.append((.unrated, "Not rated yet"))
        return out
    }

    static func passes(_ p: PourValue, _ f: Filter?) -> Bool {
        switch f {
        case nil: true
        case .mine: p.personID == nil
        case .person(let id): p.personID == id
        case .rated: p.rating != nil
        case .unrated: p.rating == nil && p.personID == nil
        case .top: (p.rating ?? 0) >= 8
        case .notes: !p.notes.isEmpty || !p.tags.isEmpty
        }
    }

    /// The log's rows: a drink's other bottles show on its own row, and search
    /// reads them too, along with who it was for, where, notes, tags and serve.
    static func rows(_ data: BarData, query: String = "", filter: Filter? = nil, custom: [Recipe] = []) -> [PourValue] {
        let words = Self.words(query)
        let parts = words.isEmpty ? [:] : Dictionary(grouping: data.pours.filter { $0.mixID != nil }, by: { $0.mixID ?? "" })
        return data.pours.filter { p in
            guard p.mixID == nil, passes(p, filter) else { return false }
            guard !words.isEmpty else { return true }
            let bottles = ([p] + (parts[p.id] ?? [])).map { data.fullName(data.expression(data.expressionID(of: $0))) }
            let person = p.personID.flatMap { id in data.people.first { $0.id == id }?.name } ?? ""
            let style = Flavor.styles.first { $0.key == p.style }?.label ?? ""
            let hay = (bottles + p.tags + [person, p.place, p.notes, style, Cocktails.name(of: p.cocktail, custom: custom)])
                .joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    private static func words(_ q: String) -> [Substring] { q.lowercased().split(whereSeparator: \.isWhitespace) }

    // MARK: Calendar

    struct Cell: Equatable {
        var day: Date
        /// Something of yours was logged that night.
        var logged = false
        /// The night's best rating.
        var best: Double?
        var future = false
    }

    /// The last `weeks` weeks, a day a cell, seven to a week from the
    /// calendar's first weekday. It shows what you logged and how good it was,
    /// never how much (App Review 1.4.3).
    static func calendar(_ data: BarData, weeks: Int, now: Date = Date(), _ cal: Calendar = .current) -> [Cell] {
        var seen: [Date: Double?] = [:]
        for p in data.myPours where p.mixID == nil {
            let n = night(p.pouredAt, cal)
            let was = seen[n] ?? nil
            seen[n] = .some([was, p.rating].compactMap { $0 }.max())
        }
        let tonight = night(now, cal)
        let back = (cal.component(.weekday, from: tonight) - cal.firstWeekday + 7) % 7 + (weeks - 1) * 7
        return (0..<weeks * 7).compactMap { i in
            cal.date(byAdding: .day, value: i - back, to: tonight).map { d in
                let day = cal.startOfDay(for: d)
                return Cell(day: day, logged: seen[day] != nil, best: seen[day] ?? nil, future: day > tonight)
            }
        }
    }

    // MARK: Picking what to log

    /// Whiskeys on the shelf you poured lately, most recent first.
    static func lately(_ data: BarData, shelf: ShelfResult, limit: Int) -> [ShelfEntry] {
        let entries = Dictionary(shelf.entries.map { ($0.expr.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [ShelfEntry] = []
        var seen = Set<String>()
        for p in data.pours where !p.away {
            guard out.count < limit else { break }
            guard let id = data.expressionID(of: p), seen.insert(id).inserted, let e = entries[id] else { continue }
            out.append(e)
        }
        return out
    }

    /// Before a search for something had out: what you had out before.
    static func hadOut(_ data: BarData, limit: Int = 5) -> [ExpressionInfo] {
        unique(data.pours.lazy.filter(\.away).compactMap { data.expression(data.expressionID(of: $0)) }, limit)
    }

    /// ... and what you're hunting, the likeliest thing to try at a bar.
    static func hunted(_ data: BarData, limit: Int = 12) -> [ExpressionInfo] {
        unique(data.wishes.lazy.filter { $0.foundAt == nil }.compactMap { data.expression($0.expressionID) }, limit)
    }

    private static func unique<S: Sequence>(_ s: S, _ limit: Int) -> [ExpressionInfo] where S.Element == ExpressionInfo {
        var seen = Set<String>()
        var out: [ExpressionInfo] = []
        for e in s where seen.insert(e.id).inserted {
            out.append(e)
            if out.count == limit { break }
        }
        return out
    }

    /// Any whiskey in the catalog; one released in batches comes before its batches.
    static func search(_ data: BarData, _ query: String, limit: Int = 40) -> [ExpressionInfo] {
        let words = Self.words(query)
        guard !words.isEmpty else { return [] }
        let hits = data.expressions
            .map { (e: $0, name: data.fullName($0)) }
            .filter { x in
                let hay = "\(x.name) \(x.e.batch ?? "") \(Batches.code(x.e.batch))".lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
            .sorted { a, b in
                let la = Batches.isListed(a.e), lb = Batches.isListed(b.e)
                return la != lb ? la : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        return hits.prefix(limit).map(\.e)
    }

    /// The size you last poured of this whiskey straight. A cocktail's measure or
    /// a pour had out says nothing about your usual.
    static func usualOz(_ data: BarData, _ exprID: String) -> Double? {
        data.pours.first { !$0.away && $0.style != "cocktail" && $0.oz > 0 && data.expressionID(of: $0) == exprID }?.oz
    }

    /// Where you had it: your own places first, then the usual ones.
    static func places(_ data: BarData) -> [String] {
        var out: [String] = []
        for p in data.pours where p.away && !p.place.isEmpty && !out.contains(p.place) {
            out.append(p.place)
            if out.count == 4 { break }
        }
        return Array((out + ["A bar", "A friend’s", "A sample", "A tasting"].filter { !out.contains($0) }).prefix(6))
    }

    /// The bottles of one whiskey a pour can come from, `first` leading. Ones
    /// that read the same (two sealed 750s) are offered once.
    static func bottles(_ data: BarData, of exprID: String, first: BottleValue) -> [BottleValue] {
        let rest = data.bottles
            .filter { $0.expressionID == exprID && $0.status != .empty && $0.id != first.id }
            .sorted { a, b in
                if a.isDefault != b.isDefault { return a.isDefault }
                if a.status != b.status { return a.status == .open }
                return a.fill != b.fill ? a.fill < b.fill : a.id < b.id
            }
        var seen = Set<String>()
        return ([first] + rest).filter { seen.insert(bottleLabel($0)).inserted }
    }

    static func bottleLabel(_ b: BottleValue) -> String {
        let level = b.status == .sealed ? "sealed" : "\(Int((b.fill * 100).rounded()))% left"
        return ([Flavor.sizeLabel(b.sizeML), level] + [b.batch, b.pick].filter { !$0.isEmpty }).joined(separator: ", ")
    }
}
