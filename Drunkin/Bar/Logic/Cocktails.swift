import Foundation

// The web app's cocktail book (shared/cocktails.js, exported to Cocktails.json
// by web-embed/cocktails.mjs) and what the shelf and pantry can make of it.
// A spec line whose ingredient can live on the shelf (gin, Campari, an orange
// liqueur) counts as on hand when a bottle of it stands there, and making the
// drink pours its measure out of that bottle. Everything else (citrus, bitters,
// mixers) is the pantry. Staples (sugar, simple syrup, ice, water) are assumed.

struct CocktailGroup: Codable, Hashable, Identifiable {
    var key: String
    var label: String
    var id: String { key }
}

struct IngredientShelf: Codable, Hashable {
    var types: [String]
    var brands: [String]?
    var name: String?
    var not: String?
}

struct CocktailIngredient: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var group: String
    var one: String?
    var juice: Bool?
    var shelf: IngredientShelf?
}

struct SpecLine: Codable, Hashable {
    var id: String
    /// Ounces, when the line is a measure.
    var oz: Double?
    /// Said as is ("2 dashes", "peel") when it isn't.
    var text: String?
    var opt: Bool?

    var optional: Bool { opt ?? false }
}

struct Recipe: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var family: String
    /// Spirit types for the base, in order of preference.
    var base: [String]
    /// The ingredient the base bottle has to be (white rum, not spiced).
    var kind: String?
    /// The base pour.
    var oz: Double
    var want: [String: Double]
    var proof: [Double]
    var spec: [SpecLine]
    var method: String
    var glass: String
    var garnish: String
    var steps: [String]
    var blurb: String
    var season: String
    var custom: Bool?

    var isCustom: Bool { custom ?? false }
}

struct CocktailBook: Codable {
    var groups: [CocktailGroup] = []
    var families: [CocktailGroup] = []
    var staples: [String] = []
    var starterPantry: [String] = []
    var ingredients: [CocktailIngredient] = []
    var recipes: [Recipe] = []
}

/// One bottle that could be the base, how well it suits, and why.
struct CocktailFit: Hashable {
    var entry: ShelfEntry
    var score: Double
    var why: String
    var nice: Bool
    var sealed: Bool
}

/// A spec line that pours out of a bottle on the shelf.
struct ShelfLine: Hashable, Identifiable {
    var index: Int
    var ingredient: String
    var oz: Double
    var optional: Bool
    var id: Int { index }
}

struct MenuItem: Hashable, Identifiable {
    var recipe: Recipe
    var bottles: [CocktailFit]
    var missing: [String]
    /// The other shelf bottles the drink would pour from.
    var uses: [ShelfEntry]
    var ready: Bool
    var id: String { recipe.id }
}

/// A drink a bottle is good in, and why.
typealias CocktailSuggestion = (recipe: Recipe, why: String, asBase: Bool, missing: [String])

/// One bottle a drink pours from, and how much.
struct MixPart: Hashable, Identifiable {
    /// "base", or the spec line's index, or "extra-<n>" for one you added.
    var key: String
    /// The ingredient it stands in for; nil for the base.
    var ingredient: String?
    var bottle: BottleValue
    var expr: ExpressionInfo
    var oz: Double
    var optional = false
    var id: String { key }
}

enum Cocktails {
    static let book: CocktailBook = {
        guard let url = Bundle.main.url(forResource: "Cocktails", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let b = try? JSONDecoder().decode(CocktailBook.self, from: data) else { return CocktailBook() }
        return b
    }()

    static let ingredientByID: [String: CocktailIngredient] = Dictionary(book.ingredients.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    static let recipeByID: [String: Recipe] = Dictionary(book.recipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    static let stapleLabels: [String: String] = [
        "sugar": "Sugar cube", "simple": "Simple syrup", "demerara": "Demerara syrup",
        "water": "Hot water", "ice": "Ice", "salt": "Salt",
    ]
    static var staples: [String] { book.staples.isEmpty ? Array(stapleLabels.keys) : book.staples }

    static let methods: [(key: String, label: String)] = [("stirred", "Stirred"), ("shaken", "Shaken"), ("built", "Built"), ("muddled", "Muddled")]
    static func methodLabel(_ key: String) -> String { methods.first { $0.key == key }?.label ?? key.capitalized }

    private struct Matcher { var name: NSRegularExpression?; var not: NSRegularExpression? }
    private static let matchers: [String: Matcher] = {
        var out: [String: Matcher] = [:]
        for i in book.ingredients {
            guard let s = i.shelf else { continue }
            out[i.id] = Matcher(name: s.name.flatMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) },
                                not: s.not.flatMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) })
        }
        return out
    }()

    private static func test(_ r: NSRegularExpression?, _ s: String) -> Bool {
        guard let r else { return false }
        return r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    // MARK: Names

    /// A recipe you added can name something the pantry doesn't track as `~Label`.
    static func label(_ id: String) -> String {
        if let i = ingredientByID[id] { return i.label }
        if let s = stapleLabels[id] { return s }
        return id.hasPrefix("~") ? String(id.dropFirst()) : id
    }

    /// How a recipe line names it: "Lemon juice" for ¾ oz, "Lemon" for a peel.
    static func lineLabel(_ line: SpecLine) -> String {
        guard let i = ingredientByID[line.id], let one = i.one else { return label(line.id) }
        return (i.juice ?? false) && line.oz != nil ? "\(one) juice" : one
    }

    static func amountLabel(_ line: SpecLine, n: Int = 1) -> String {
        if let oz = line.oz { return ozText(oz * Double(n)) }
        let t = line.text ?? ""
        guard n > 1, let first = t.split(separator: " ").first, let k = Int(first) else { return t }
        return "\(k * n)" + t.dropFirst(first.count)
    }

    /// ¾ oz, 1½ oz: the way a recipe card says it.
    static func ozText(_ oz: Double) -> String {
        let whole = Int(oz.rounded(.down))
        let rest = oz - Double(whole)
        let fractions: [(Double, String)] = [(0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.375, "⅜"), (0.5, "½"), (0.625, "⅝"), (2.0 / 3, "⅔"), (0.75, "¾"), (0.875, "⅞")]
        if rest < 0.01 { return "\(whole) oz" }
        if let f = fractions.first(where: { abs($0.0 - rest) < 0.02 }) { return whole == 0 ? "\(f.1) oz" : "\(whole)\(f.1) oz" }
        return "\(oz.formatted(.number.precision(.fractionLength(0...2)))) oz"
    }

    /// How much a spec line takes out of a bottle, in ounces; 0 when it isn't a
    /// measure ("2 dashes", "peel"). A rinse or a barspoon is a little.
    static func pourOz(_ line: SpecLine) -> Double {
        if let oz = line.oz { return oz }
        let t = (line.text ?? "").trimmingCharacters(in: .whitespaces)
        if let m = ozPattern?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range(at: 1), in: t) {
            return Double(t[r]) ?? 0
        }
        let lower = t.lowercased()
        if lower.contains("bar spoon") || lower.contains("barspoon") {
            return 0.125 * Double(Int(lower.split(separator: " ").first ?? "") ?? 1)
        }
        if lower.contains("rinse") { return 0.125 }
        return 0
    }

    private static let ozPattern = try? NSRegularExpression(pattern: "^(\\d+(?:\\.\\d+)?)\\s*oz", options: .caseInsensitive)

    // MARK: The shelf as ingredients

    static func isLive(_ e: ShelfEntry) -> Bool { e.front.status != .empty }

    private static func name(_ e: ShelfEntry) -> String { "\(e.brand?.name ?? "") \(e.expr.name)" }

    /// Does this shelf entry stand in for ingredient `id`?
    static func shelfMatches(_ id: String, _ e: ShelfEntry) -> Bool {
        guard let s = ingredientByID[id]?.shelf, s.types.contains(e.expr.type) else { return false }
        let n = name(e)
        let m = matchers[id]
        if test(m?.not, n) { return false }
        if s.brands == nil && s.name == nil { return true }
        return (s.brands?.contains(e.expr.brand) ?? false) || test(m?.name, n)
    }

    /// The special stuff gets a nudge back toward the glass.
    static func tooNice(_ e: ShelfEntry) -> Bool {
        e.expr.tagSet.contains("btac") || e.expr.tagSet.contains("limited") || (e.expr.msrp ?? 0) >= 100
            || (e.expr.age ?? 0) >= 15 || (e.stats?.rating ?? 0) >= 9
    }

    private static func level(_ e: ShelfEntry) -> Double { BarStore.levelOf(e.front) }

    /// Bottles on the shelf for an ingredient, the one to reach for first: an
    /// everyday bottle before a special one, open before sealed, the emptier first.
    static func shelfFor(_ id: String, _ entries: [ShelfEntry]) -> [ShelfEntry] {
        guard ingredientByID[id]?.shelf != nil else { return [] }
        return entries.filter { isLive($0) && shelfMatches(id, $0) }.sorted { a, b in
            let na = tooNice(a), nb = tooNice(b)
            if na != nb { return !na }
            let sa = a.front.status == .sealed, sb = b.front.status == .sealed
            if sa != sb { return !sa }
            if level(a) != level(b) { return level(a) < level(b) }
            return (a.expr.msrp ?? 50) < (b.expr.msrp ?? 50)
        }
    }

    static func onShelf(_ id: String) -> Bool { ingredientByID[id]?.shelf != nil }

    /// On hand: in the pantry, or a bottle of it on the shelf.
    static func hasIt(_ id: String, pantry: Set<String>, entries: [ShelfEntry]) -> Bool {
        pantry.contains(id) || !shelfFor(id, entries).isEmpty
    }

    /// Every ingredient a recipe needs that isn't a staple.
    static func needs(_ r: Recipe, optional: Bool = false) -> [String] {
        r.spec.filter { !staples.contains($0.id) && !$0.id.hasPrefix("~") && (optional || !$0.optional) }.map(\.id)
    }

    static func missing(_ r: Recipe, pantry: Set<String>, entries: [ShelfEntry]) -> [String] {
        needs(r).filter { !hasIt($0, pantry: pantry, entries: entries) }
    }

    // MARK: The base bottle

    private static let flavored = try? NSRegularExpression(pattern: "spiced|coconut|vanilla|cinnamon|honey|apple|peach|flavou?red", options: .caseInsensitive)

    /// How well one shelf entry suits a recipe's base, 0...1, with a reason, or nil.
    static func fit(_ r: Recipe, _ e: ShelfEntry) -> CocktailFit? {
        guard isLive(e), let at = r.base.firstIndex(of: e.expr.type) else { return nil }
        if let k = r.kind, !shelfMatches(k, e) { return nil }
        let type = 1 - Double(at) * 0.08
        let want = r.want.sorted { $0.value > $1.value }
        let wsum = want.reduce(0) { $0 + $1.value }
        let values = e.expr.flavorValues
        let axis: (String) -> Double = { k in Flavor.index(k).map { values[$0] } ?? 2 }
        let flav = wsum > 0 ? want.reduce(0) { $0 + $1.value * axis($1.key) } / (5 * wsum) : 0.6
        let p = e.expr.proof
        let lo = r.proof.first ?? 0, hi = r.proof.count > 1 ? r.proof[1] : 200
        let proofFit: Double = {
            guard let p else { return 0.7 }
            if p < lo { return max(0.3, 1 - (lo - p) / 25) }
            if p > hi { return max(0.3, 1 - (p - hi) / 25) }
            return 1
        }()
        let isFlavored = r.kind == nil && test(flavored, e.expr.name)
        let nice = tooNice(e)
        let sealed = e.front.status == .sealed
        let lastDrops = !sealed && e.front.fill < 0.15
        let cheap = wsum > 0 ? 1 : 1 - min(e.expr.msrp ?? 40, 120) / 600
        var score = type * (0.35 + 0.65 * flav) * proofFit * cheap
        score *= (isFlavored ? 0.4 : 1) * (nice ? 0.45 : 1) * (sealed ? 0.75 : 1) * (lastDrops ? 1.05 : 1)
        score *= 1 + Double(min(e.backups.count, 2)) * 0.03

        var why: [String] = []
        if let top = want.first(where: { axis($0.key) >= 3 }), let i = Flavor.index(top.key) {
            why.append("\(Flavor.axes[i].label.lowercased())-forward")
        }
        if let p, wsum > 0 {
            let proof = Flavor.proofLabel(p)
            why.append(proofFit == 1 ? "\(proof) proof is right in the pocket" : p > hi ? "\(proof) proof runs hot here" : "\(proof) proof is a little light")
        }
        if isFlavored { why.append("the flavor will show") }
        if nice { why.append("almost too nice to mix") } else if (e.expr.msrp ?? 99) <= 40 { why.append("a workhorse bottle") }
        if lastDrops { why.append("finishes off the bottle") }
        if sealed { why.append("still sealed") }
        return CocktailFit(entry: e, score: score, why: why.joined(separator: " · "), nice: nice, sealed: sealed)
    }

    /// The live bottles for every ingredient that can stand on the shelf, so a
    /// whole menu matches each ingredient against the shelf once.
    private static func stock(_ live: [ShelfEntry]) -> [String: [ShelfEntry]] {
        var out: [String: [ShelfEntry]] = [:]
        for i in book.ingredients where i.shelf != nil { out[i.id] = shelfFor(i.id, live) }
        return out
    }

    static func bottles(for r: Recipe, _ entries: [ShelfEntry], limit: Int = 3) -> [CocktailFit] {
        Array(entries.compactMap { fit(r, $0) }.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// The spec lines that come out of a bottle on the shelf. A dash or a peel
    /// isn't a pour; a rinse or a barspoon is.
    static func shelfLines(_ r: Recipe) -> [ShelfLine] {
        r.spec.enumerated().compactMap { i, line in
            let oz = pourOz(line)
            guard onShelf(line.id), oz > 0 else { return nil }
            return ShelfLine(index: i, ingredient: line.id, oz: oz, optional: line.optional)
        }
    }

    // MARK: The menu

    /// Your favorites first, then makeable drinks, then those one ingredient
    /// away, ranked by how well the best bottle suits them.
    static func menu(_ entries: [ShelfEntry], pantry: Set<String>, recipes: [Recipe], favorites: Set<String> = []) -> [MenuItem] {
        let live = entries.filter(isLive)
        let stock = Self.stock(live)
        return recipes.map { r -> MenuItem in
            let b = bottles(for: r, live)
            let miss = needs(r).filter { !pantry.contains($0) && (stock[$0] ?? []).isEmpty }
            let uses = shelfLines(r).compactMap { stock[$0.ingredient]?.first }
            return MenuItem(recipe: r, bottles: b, missing: miss, uses: uses, ready: miss.isEmpty && !b.isEmpty)
        }
        .sorted { a, b in
            let fa = favorites.contains(a.recipe.id), fb = favorites.contains(b.recipe.id)
            if fa != fb { return fa }
            if a.ready != b.ready { return a.ready }
            if a.bottles.isEmpty != b.bottles.isEmpty { return !a.bottles.isEmpty }
            if a.missing.count != b.missing.count { return a.missing.count < b.missing.count }
            if a.uses.count != b.uses.count { return a.uses.count > b.uses.count }
            return (a.bottles.first?.score ?? 0) > (b.bottles.first?.score ?? 0)
        }
    }

    /// Drinks this bottle is good in, best first: as the base, or as one of the
    /// other bottles in it (Aperol in a Paper Plane).
    static func recipes(for entry: ShelfEntry, pantry: Set<String>, entries: [ShelfEntry], recipes: [Recipe], favorites: Set<String> = [], limit: Int = 8) -> [CocktailSuggestion] {
        guard isLive(entry) else { return [] }
        let stock = Self.stock(entries.filter(isLive))
        var out: [(recipe: Recipe, why: String, asBase: Bool, missing: [String], score: Double)] = []
        for r in recipes {
            let miss = needs(r).filter { !pantry.contains($0) && (stock[$0] ?? []).isEmpty }
            if let f = fit(r, entry) {
                out.append((r, f.why, true, miss, f.score))
            } else if let line = shelfLines(r).first(where: { shelfMatches($0.ingredient, entry) }) {
                out.append((r, "goes in as the \(label(line.ingredient).lowercased())", false, miss, 0.5))
            }
        }
        return out.sorted { a, b in
            let fa = favorites.contains(a.recipe.id), fb = favorites.contains(b.recipe.id)
            if fa != fb { return fa }
            return a.missing.isEmpty != b.missing.isEmpty ? a.missing.isEmpty : a.score > b.score
        }
        .prefix(limit)
        .map { ($0.recipe, $0.why, $0.asBase, $0.missing) }
    }

    /// The ingredient that would unlock the most new drinks.
    static func bestBuy(_ menu: [MenuItem]) -> (id: String, unlocks: [String])? {
        var counts: [String: [String]] = [:]
        for m in menu where m.missing.count == 1 && !m.bottles.isEmpty { counts[m.missing[0], default: []].append(m.recipe.name) }
        guard let best = counts.max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key > $1.key }) else { return nil }
        return (best.key, best.value)
    }

    /// How many more drinks become makeable if `id` joins the pantry.
    static func unlocks(_ id: String, _ menu: [MenuItem]) -> Int {
        menu.filter { $0.missing == [id] && !$0.bottles.isEmpty }.count
    }

    private static func season(_ d: Date) -> String {
        let m = Calendar.current.component(.month, from: d) - 1
        return ["winter", "winter", "spring", "spring", "summer", "summer", "summer", "summer", "fall", "fall", "fall", "winter"][m]
    }

    /// Tonight's cocktail: a makeable drink for the season, the same all evening.
    static func tonight(_ menu: [MenuItem], at d: Date = Date()) -> MenuItem? {
        let ready = menu.filter(\.ready)
        guard !ready.isEmpty else { return nil }
        let s = season(d)
        let pool = ready.filter { $0.recipe.season == s || $0.recipe.season == "any" }
        let list = pool.isEmpty ? ready : pool
        let night = d.addingTimeInterval(-5 * 3600)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: night)
        // Typed steps: slower Macs (and Xcode 26.3) can't type-check these as single expressions.
        let year: Int = c.year ?? 0
        let month: Int = (c.month ?? 1) - 1
        let day: Int = c.day ?? 1
        let k = UInt64(year * 400 + month * 32 + day)
        let hash: UInt64 = (k &* 2_654_435_761) % 4_294_967_296
        return list[Int(hash % UInt64(list.count))]
    }

    // MARK: Mixing

    /// Everything `n` drinks pour, bottle by bottle: the base from `base`, each
    /// shelf line from `picks[index]` (a shelf entry, or nil to leave it out),
    /// or else the first bottle of it on the shelf.
    static func parts(_ r: Recipe, base: ShelfEntry?, n: Int, picks: [Int: ShelfEntry?], entries: [ShelfEntry]) -> [MixPart] {
        var out: [MixPart] = []
        if let base { out.append(MixPart(key: "base", ingredient: nil, bottle: base.front, expr: base.expr, oz: r.oz * Double(n))) }
        let live = entries.filter(isLive)
        for line in shelfLines(r) {
            let entry: ShelfEntry? = picks.keys.contains(line.index) ? (picks[line.index] ?? nil) : shelfFor(line.ingredient, live).first
            if let entry {
                out.append(MixPart(key: "\(line.index)", ingredient: line.ingredient, bottle: entry.front, expr: entry.expr,
                                   oz: line.oz * Double(n), optional: line.optional))
            }
        }
        return out
    }

    /// Each bottle's level after the parts are poured, in order; a bottle used
    /// twice keeps going down.
    static func levels(after parts: [MixPart]) -> [String: (before: Double, after: Double)] {
        var out: [String: (before: Double, after: Double)] = [:]
        for p in parts {
            let was = out[p.bottle.id]?.after ?? BarStore.levelOf(p.bottle)
            let now = max(0, was - PourMath.ozToFill(p.oz, ml: p.bottle.sizeML))
            out[p.bottle.id] = (out[p.bottle.id]?.before ?? was, now)
        }
        return out
    }

    // MARK: Your history

    struct Made: Hashable {
        var count = 0
        var ratings: [Double] = []
        var last: Date?
        var rating: Double? {
            ratings.isEmpty ? nil : ((ratings.reduce(0, +) / Double(ratings.count)) * 2).rounded() / 2
        }
    }

    /// Drinks you've made, by recipe id (or name, for one typed in): the lead
    /// pour of each mix counts once.
    static func made(_ data: BarData) -> [String: Made] {
        var out: [String: Made] = [:]
        for p in data.pours where p.style == "cocktail" && p.mixID == nil && !p.cocktail.isEmpty {
            var m = out[p.cocktail] ?? Made()
            m.count += 1
            if p.personID == nil, let r = p.rating { m.ratings.append(r) }
            if m.last.map({ p.pouredAt > $0 }) ?? true { m.last = p.pouredAt }
            out[p.cocktail] = m
        }
        return out
    }

    /// What a cocktail pour was: a recipe's name, or the name typed in.
    static func name(of cocktail: String, custom: [Recipe]) -> String {
        if let r = recipeByID[cocktail] ?? custom.first(where: { $0.id == cocktail }) { return r.name }
        return cocktail
    }

    // MARK: Your recipes

    static func slug(_ name: String) -> String {
        var out = ""
        var dash = false
        for ch in name.lowercased().folding(options: .diacriticInsensitive, locale: nil) {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch); dash = false } else if !dash && !out.isEmpty { out.append("-"); dash = true }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return String(out.prefix(30)).isEmpty ? "drink" : String(out.prefix(30))
    }

    /// A recipe you wrote, tidied: a `my-` id that collides with nothing, at
    /// most 16 lines, amounts kept sane.
    static func clean(_ r: Recipe, taken: Set<String>) -> Recipe? {
        var r = r
        r.name = Sanitize.line(r.name, max: 60)
        r.base = r.base.filter { SpiritKind(rawValue: $0) != nil }
        guard !r.name.isEmpty, !r.base.isEmpty else { return nil }
        if !r.id.hasPrefix("my-") || taken.contains(r.id) {
            let s = slug(r.name)
            var id = "my-\(s)"
            var i = 2
            while taken.contains(id) { id = "my-\(s)-\(i)"; i += 1 }
            r.id = id
        }
        r.oz = r.oz > 0 ? min(8, r.oz) : 2
        r.spec = Array(r.spec.compactMap { line -> SpecLine? in
            var l = line
            if l.id.hasPrefix("~") {
                let t = Sanitize.line(String(l.id.dropFirst()), max: 40)
                guard !t.isEmpty else { return nil }
                l.id = "~" + t
            } else if ingredientByID[l.id] == nil && stapleLabels[l.id] == nil {
                return nil
            }
            if let oz = l.oz { l.oz = oz > 0 && oz <= 32 ? oz : nil }
            l.text = l.oz == nil ? Sanitize.line(l.text ?? "", max: 30).nonEmptyOr("1") : nil
            l.opt = l.optional ? true : nil
            return l
        }.prefix(16))
        r.kind = r.kind.flatMap { ingredientByID[$0]?.shelf != nil ? $0 : nil }
        r.family = family(of: r.base.first ?? "")
        r.method = methods.contains { $0.key == r.method } ? r.method : "stirred"
        r.glass = Sanitize.line(r.glass, max: 40)
        r.garnish = Sanitize.line(r.garnish, max: 60)
        r.steps = Array(r.steps.map { Sanitize.line($0, max: 240) }.filter { !$0.isEmpty }.prefix(12))
        r.blurb = Sanitize.line(r.blurb, max: 160)
        r.want = [:]
        r.proof = [0, 200]
        r.season = "any"
        r.custom = true
        return r
    }

    static func family(of type: String) -> String {
        if let k = SpiritKind(rawValue: type), k.isWhiskey || k == .flavored { return "whiskey" }
        return ["gin", "rum", "tequila", "vodka", "brandy"].contains(type) ? type : "liqueur"
    }

    /// Spirit types a base can be, for the editor: the first one picked leads.
    static let baseChoices: [(key: String, label: String, types: [String])] = [
        ("bourbon", "Bourbon", ["bourbon", "wheated", "rye", "tennessee", "american"]),
        ("rye", "Rye", ["rye", "bourbon", "canadian", "american"]),
        ("whiskey", "Any whiskey", ["bourbon", "wheated", "rye", "tennessee", "american", "american-single-malt", "canadian", "irish", "japanese", "scotch"]),
        ("scotch", "Scotch", ["scotch"]),
        ("irish", "Irish", ["irish"]),
        ("gin", "Gin", ["gin"]),
        ("vodka", "Vodka", ["vodka"]),
        ("rum", "Rum", ["rum"]),
        ("tequila", "Tequila / mezcal", ["tequila"]),
        ("brandy", "Brandy", ["brandy"]),
        ("liqueur", "Liqueur", ["liqueur", "other"]),
    ]
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String { isEmpty ? fallback : self }
}
