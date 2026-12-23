import Foundation

// "What should I pour?": a port of the web app's shared/picker.js, so the
// rankings, random picks and flights come out the same.

struct PickItem: Identifiable, Hashable {
    var id: String          // front bottle id
    var exprID: String
    var name: String
    var brand: String
    var type: String
    var proof: Double?
    var age: Double?
    var tags: [String]
    var flavor: [Double]
    var rating: Double?
    var lastPoured: Date?
    var sealed: Bool
}

struct Scored: Identifiable, Hashable {
    var item: PickItem
    var score: Double
    var why: [String]
    var id: String { item.id }
}

/// xorshift32, the same generator as the web app.
struct XorShift {
    private var s: UInt32
    init(seed: UInt64) { s = UInt32(truncatingIfNeeded: seed); if s == 0 { s = 1 } }
    mutating func next() -> Double {
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Double(s % 1_000_000) / 1_000_000
    }
}

enum BarPicker {
    static let fallbackProof = 100.0
    static func proof(_ it: PickItem) -> Double { it.proof ?? fallbackProof }

    static func items(_ data: BarData, shelf: ShelfResult, includeSealed: Bool = false) -> [PickItem] {
        shelf.entries.filter { $0.front.status == .open || includeSealed }.map { item($0, data) }
    }

    static func item(_ e: ShelfEntry, _ data: BarData) -> PickItem {
        PickItem(id: e.front.id, exprID: e.expr.id, name: data.fullName(e.expr), brand: e.brand?.name ?? "",
                 type: e.expr.type, proof: e.expr.proof, age: e.expr.age, tags: e.expr.tags ?? [],
                 flavor: e.expr.flavorValues, rating: e.stats?.rating, lastPoured: e.stats?.last,
                 sealed: e.front.status == .sealed)
    }

    struct Options {
        var proofMin: Double?
        var proofMax: Double?
        var fresh = false
        var types: [String] = []
        var moods: [String] = []
        var now = Date()
    }

    private static func weights(_ moods: [String]) -> (w: [Double], lo: Double?, hi: Double?) {
        var w = [Double](repeating: 0, count: Flavor.axes.count)
        var lo: Double?, hi: Double?
        for k in moods {
            guard let m = Flavor.moods.first(where: { $0.key == k }) else { continue }
            for (axis, v) in m.weights { if let i = Flavor.index(axis) { w[i] += v } }
            if let x = m.proofMin { lo = max(lo ?? 0, x) }
            if let x = m.proofMax { hi = min(hi ?? 999, x) }
        }
        return (w, lo, hi)
    }

    static func score(_ item: PickItem, moods: [String], options o: Options = Options()) -> (score: Double, why: [String]) {
        let (w, mlo, mhi) = weights(moods)
        let lo = o.proofMin ?? mlo
        let hi = o.proofMax ?? mhi
        let total = w.reduce(0, +)
        let f = item.flavor
        var why: [String] = []

        var fit = 0.5
        if total > 0 {
            var acc = 0.0
            for i in w.indices { acc += w[i] * (i < f.count ? f[i] : 0) }
            fit = acc / (5 * total)
            // Typed steps: slower Macs (and Xcode 26.3) can't type-check this as one chain.
            var strong: [(i: Int, v: Double)] = []
            for i in w.indices {
                let level: Double = i < f.count ? f[i] : 0
                let v: Double = w[i] * level
                if v > 0 && level >= 3 { strong.append((i: i, v: v)) }
            }
            strong.sort { $0.v > $1.v }
            let top: [String] = strong.prefix(2).map { Flavor.axes[$0.i].label.lowercased() }
            if top.count > 1 { why.append("\(top[0].capitalized) and \(top[1])") } else if let t = top.first { why.append("\(t.capitalized)-forward") }
        }

        var s = fit
        let p = proof(item)
        if let lo, p < lo { s -= 0.35 + (lo - p) / 100 }
        if let hi, p > hi { s -= 0.35 + (p - hi) / 100 }
        if let pr = item.proof { why.append("\(Flavor.proofLabel(pr)) proof") }

        if let r = item.rating {
            s += ((r - 6) / 4) * 0.12
            if r >= 8 { why.append("you rated it \(r.formatted())") }
        }

        if let last = item.lastPoured {
            let days = o.now.timeIntervalSince(last) / 86_400
            if o.fresh { s += min(days, 60) / 60 * 0.15 }
            if days < 2 { s -= 0.08 }
            if o.fresh && days > 30 { why.append("not poured in \(Int(days.rounded())) days") }
        } else if o.fresh {
            s += 0.15
            why.append("never logged a pour")
        }
        return (s, why)
    }

    static func rank(_ items: [PickItem], moods: [String], options: Options = Options()) -> [Scored] {
        items.map { it -> Scored in
            let r = score(it, moods: moods, options: options)
            return Scored(item: it, score: r.score, why: r.why)
        }
        .sorted { a, b in a.score != b.score ? a.score > b.score : proof(a.item) < proof(b.item) }
    }

    /// Weighted random: anything in range is possible, better matches more likely.
    static func random(_ items: [PickItem], options o: Options, seed: UInt64) -> PickItem? {
        var r = XorShift(seed: seed)
        let pool = items.filter { it in
            let p = proof(it)
            if let lo = o.proofMin, p < lo { return false }
            if let hi = o.proofMax, p > hi { return false }
            if !o.types.isEmpty && !o.types.contains(it.type) { return false }
            return true
        }
        guard !pool.isEmpty else { return nil }
        let weights = pool.map { max(0.05, score($0, moods: o.moods, options: o).score + 0.5) }
        var x = r.next() * weights.reduce(0, +)
        for (i, w) in weights.enumerated() {
            x -= w
            if x <= 0 { return pool[i] }
        }
        return pool.last
    }

    // MARK: Flights

    struct Theme: Identifiable, Hashable {
        let key: String
        let label: String
        let blurb: String
        var id: String { key }
    }

    static let themes: [Theme] = [
        Theme(key: "surprise", label: "Surprise me", blurb: "A spread across the shelf"),
        Theme(key: "wheaters", label: "Wheaters", blurb: "Soft, sweet, wheated mash bills"),
        Theme(key: "rye", label: "Rye night", blurb: "Spice and pumpernickel"),
        Theme(key: "toasted", label: "Toasted face-off", blurb: "Toasted barrels head to head"),
        Theme(key: "barrel-proof", label: "Barrel-proof gauntlet", blurb: "Uncut and hot"),
        Theme(key: "bib", label: "Bottled in Bond", blurb: "100 proof, 4+ years, one distillery, one season"),
        Theme(key: "finished", label: "Cask finishes", blurb: "Wine, rum, maple, sherry and more"),
        Theme(key: "brand", label: "Brand ladder", blurb: "One brand, climbing the lineup"),
        Theme(key: "age", label: "Age ladder", blurb: "Young to old"),
        Theme(key: "dessert", label: "Dessert flight", blurb: "Sweet, toasty, after-dinner"),
    ]

    static func pool(_ items: [PickItem], theme: String) -> [PickItem] {
        let dessert = Flavor.index("dessert") ?? 5
        switch theme {
        case "wheaters": return items.filter { $0.type == "wheated" }
        case "rye": return items.filter { $0.type == "rye" }
        case "toasted": return items.filter { $0.tags.contains("toasted") }
        case "barrel-proof": return items.filter { $0.tags.contains("barrel-proof") || proof($0) >= 110 }
        case "bib": return items.filter { $0.tags.contains("bib") }
        case "finished": return items.filter { $0.tags.contains("finished") }
        case "brand":
            let by = Dictionary(grouping: items, by: \.brand)
            return by.values.max { a, b in a.count != b.count ? a.count < b.count : (a.first?.brand ?? "") > (b.first?.brand ?? "") } ?? []
        case "age": return items.filter { $0.age != nil }
        case "dessert": return items.filter { (dessert < $0.flavor.count ? $0.flavor[dessert] : 0) >= 4 }
        default: return items
        }
    }

    static func availableThemes(_ items: [PickItem], min: Int = 3) -> [Theme] {
        themes.filter { pool(items, theme: $0.key).count >= min }
    }

    private static func dist(_ a: PickItem, _ b: PickItem) -> Double {
        var d = 0.0
        for i in 0..<Flavor.axes.count {
            let x = i < a.flavor.count ? a.flavor[i] : 0, y = i < b.flavor.count ? b.flavor[i] : 0
            d += (x - y) * (x - y)
        }
        return d.squareRoot() + abs(proof(a) - proof(b)) / 15
    }

    /// Start from a random item, then greedily add the one farthest from
    /// everything chosen so the flight has contrast; pour low to high.
    static func buildFlight(_ items: [PickItem], theme: String, count: Int = 4, seed: UInt64) -> [PickItem] {
        var left = pool(items, theme: theme)
        guard !left.isEmpty else { return [] }
        var r = XorShift(seed: seed)
        var chosen = [left.remove(at: Int(r.next() * Double(left.count)))]
        while chosen.count < count && !left.isEmpty {
            var best = 0, bestD = -1.0
            for (i, cand) in left.enumerated() {
                let d = (chosen.map { dist($0, cand) }.min() ?? 0) + r.next() * 0.75
                if d > bestD { bestD = d; best = i }
            }
            chosen.append(left.remove(at: best))
        }
        let byAge = theme == "age"
        return chosen.sorted { a, b in
            let ka = byAge ? (a.age ?? 0) : proof(a), kb = byAge ? (b.age ?? 0) : proof(b)
            return ka != kb ? ka < kb : proof(a) < proof(b)
        }
    }

    static func letter(_ i: Int) -> String { String(UnicodeScalar(65 + min(25, max(0, i)))!) }
}
