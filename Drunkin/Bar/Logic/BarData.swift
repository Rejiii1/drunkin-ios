import Foundation

// Value copies of everything in the bar. Pure logic, views and tests work on
// these; only BarStore touches Core Data. Shapes follow the web app's export.

enum BottleState: String, Codable, CaseIterable {
    case sealed, open, empty

    var label: String {
        switch self {
        case .sealed: "Sealed"
        case .open: "Open"
        case .empty: "Empty"
        }
    }
}

struct BottleValue: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var legacyID: Int?
    var expressionID = ""
    var status: BottleState = .sealed
    var fill = 1.0
    var sizeML = 750
    var purchasedAt: Date?
    var price: Double?
    var store = ""
    var openedAt: Date?
    var killedAt: Date?
    var pick = ""
    var barrel = ""
    var notes = ""
    var isDefault = false
    var exit = ""
    var exitNote = ""
    var exitPrice: Double?
    var createdAt: Date?
    var updatedAt: Date?
    var hasPhoto = false
    /// A store pick or a batch the catalog doesn't know (yet), on a line's base
    /// (Logic/Batches.swift): its own batch, proof and age.
    var batch = ""
    var proof: Double?
    var age: Double?
}

extension BottleValue {
    /// Makes the level and dates agree with the status after it's been changed
    /// by hand: a sealed bottle is full and was never opened, one back on the
    /// shelf isn't finished any more, a finished one is empty. One that was
    /// gifted, traded or sold keeps what was in it.
    mutating func settle(now: Date = Date()) {
        switch status {
        case .sealed:
            fill = 1
            openedAt = nil
            killedAt = nil
            exit = ""
            exitNote = ""
            exitPrice = nil
        case .open:
            openedAt = openedAt ?? now
            killedAt = nil
            exit = ""
            exitNote = ""
            exitPrice = nil
        case .empty:
            killedAt = killedAt ?? now
            if exit.isEmpty { fill = 0 }
        }
    }
}

struct PourValue: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var legacyID: Int?
    var bottleID: String?
    var expressionID: String?
    var pouredAt = Date()
    var oz = 1.5
    var style = "neat"
    var rating: Double?
    var notes = ""
    var tags: [String] = []
    var flightID: String?
    var cocktail = ""
    var away = false
    var place = ""
    var personID: String?
    var mixID: String?
}

struct PersonValue: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var legacyID: Int?
    var name = ""
    var hidden = false
}

struct Sighting: Codable, Hashable {
    var at: Date?
    var store = ""
    var price: Double?
    var note = ""
}

enum WishPriority: String, Codable, CaseIterable, Identifiable {
    case unicorn, want, maybe
    var id: String { rawValue }
    var label: String {
        switch self {
        case .unicorn: "Unicorn"
        case .want: "Want"
        case .maybe: "Maybe"
        }
    }
}

struct WishValue: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var legacyID: Int?
    var expressionID: String?
    var name = ""
    var brandName = ""
    var priority: WishPriority = .want
    var targetPrice: Double?
    var seenPrice: Double?
    var notes = ""
    var sightings: [Sighting] = []
    var foundAt: Date?
    var createdAt: Date?
}

struct FlightNote: Codable, Hashable {
    var rating: Double?
    var notes = ""
}

struct FlightValue: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var legacyID: Int?
    var name = ""
    var theme = "surprise"
    var blind = false
    var revealed = false
    var tasting = false
    /// Bottle ids in pour order.
    var items: [String] = []
    /// Keyed by bottle id.
    var notes: [String: FlightNote] = [:]
    var createdAt: Date?
}

struct BlendValue: Codable, Hashable {
    var bottleID: String
    var expressionID: String
    var ml: Double
    var at: Date?
}

/// Everything, as the web app's `data` object.
struct BarData {
    /// Goes up whenever anything here changes, so views that are costly to
    /// rebuild (the 3D bar) can tell without comparing it all.
    var revision = 0
    var companies: [CompanyInfo] = []
    var brands: [BrandInfo] = []
    var expressions: [ExpressionInfo] = []
    var collections: [CollectionInfo] = []
    var bottles: [BottleValue] = []
    var pours: [PourValue] = []
    var people: [PersonValue] = []
    var wishes: [WishValue] = []
    var flights: [FlightValue] = []
    var blends: [BlendValue] = []
    var blantonsLetters = ""

    private(set) var companyByID: [String: CompanyInfo] = [:]
    private(set) var brandByID: [String: BrandInfo] = [:]
    private(set) var expressionByID: [String: ExpressionInfo] = [:]
    private(set) var bottleByID: [String: BottleValue] = [:]

    /// `catalog`: false when only bottles or pours changed.
    mutating func reindex(catalog: Bool = true) {
        bottleByID = Dictionary(bottles.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        guard catalog else { return }
        companyByID = Dictionary(companies.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        brandByID = Dictionary(brands.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        expressionByID = Dictionary(expressions.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
    }

    func expression(_ id: String?) -> ExpressionInfo? { id.flatMap { expressionByID[$0] } }
    func brand(of e: ExpressionInfo?) -> BrandInfo? { e.flatMap { brandByID[$0.brand] } }
    func company(of b: BrandInfo?) -> CompanyInfo? { b.flatMap { companyByID[$0.company] } }

    func fullName(_ e: ExpressionInfo?) -> String {
        guard let e else { return "" }
        let b = brand(of: e)?.name ?? ""
        return e.name.lowercased().hasPrefix(b.lowercased()) ? e.name : "\(b) \(e.name)".trimmingCharacters(in: .whitespaces)
    }

    /// Your own pours. Pours made for someone else empty the bottle but don't
    /// count toward your ratings or stats.
    var myPours: [PourValue] { pours.filter { $0.personID == nil } }

    func expressionID(of p: PourValue) -> String? {
        if let e = p.expressionID, !e.isEmpty { return e }
        return p.bottleID.flatMap { bottleByID[$0]?.expressionID }
    }
}

struct BarPourStats: Hashable {
    var count = 0
    var ratings: [Double] = []
    var last: Date?
    /// Average rating, rounded to the nearest half point.
    var rating: Double? {
        guard !ratings.isEmpty else { return nil }
        return ((ratings.reduce(0, +) / Double(ratings.count)) * 2).rounded() / 2
    }
}

struct ShelfEntry: Identifiable, Hashable {
    /// The whiskey as the front bottle shows it: a store pick or an unlisted batch
    /// with its own batch, proof and age (Batches.withBottle).
    var expr: ExpressionInfo
    var brand: BrandInfo?
    var company: CompanyInfo?
    /// The bottle you pour from: the one marked default, else the emptiest open one, else a sealed one.
    var front: BottleValue
    var open: [BottleValue]
    var backups: [BottleValue]
    var bottles: [BottleValue]
    var stats: BarPourStats?
    var id: String { expr.id }
}

struct GoneBottle: Identifiable, Hashable {
    var bottle: BottleValue
    var expr: ExpressionInfo
    var brand: BrandInfo?
    var id: String { bottle.id }
}

struct ShelfResult {
    var entries: [ShelfEntry] = []
    /// Finished bottles.
    var deadSoldiers: [GoneBottle] = []
    /// Given away, traded or sold.
    var departed: [GoneBottle] = []
}

enum Derive {
    static func pourStats(_ data: BarData) -> [String: BarPourStats] {
        var out: [String: BarPourStats] = [:]
        for p in data.myPours {
            guard let e = data.expressionID(of: p) else { continue }
            var s = out[e] ?? BarPourStats()
            s.count += 1
            if let r = p.rating { s.ratings.append(r) }
            if !p.away, s.last.map({ p.pouredAt > $0 }) ?? true { s.last = p.pouredAt }
            out[e] = s
        }
        return out
    }

    static func shelf(_ data: BarData) -> ShelfResult {
        let stats = pourStats(data)
        var groups: [String: [BottleValue]] = [:]
        var empties: [BottleValue] = []
        for b in data.bottles {
            if b.status == .empty { empties.append(b) } else { groups[b.expressionID, default: []].append(b) }
        }
        var r = ShelfResult()
        for (exprID, bottles) in groups {
            guard let expr = data.expressionByID[exprID] else { continue }
            let open = bottles.filter { $0.status == .open }.sorted { a, b in
                a.isDefault != b.isDefault ? a.isDefault : a.fill < b.fill
            }
            let sealed = bottles.filter { $0.status == .sealed }.sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
            guard let front = bottles.first(where: \.isDefault) ?? open.first ?? sealed.first else { continue }
            let brand = data.brand(of: expr)
            r.entries.append(ShelfEntry(expr: Batches.withBottle(expr, front), brand: brand, company: data.company(of: brand), front: front,
                                        open: open, backups: sealed.filter { $0.id != front.id }, bottles: bottles,
                                        stats: stats[exprID]))
        }
        let names = Dictionary(r.entries.map { ($0.id, data.fullName($0.expr)) }, uniquingKeysWith: { a, _ in a })
        r.entries.sort {
            let c = (names[$0.id] ?? "").localizedCaseInsensitiveCompare(names[$1.id] ?? "")
            return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
        }
        let gone: ([BottleValue]) -> [GoneBottle] = { list in
            list.compactMap { b in
                data.expressionByID[b.expressionID].map { GoneBottle(bottle: b, expr: $0, brand: data.brand(of: $0)) }
            }
            .sorted { ($0.bottle.killedAt ?? .distantPast) > ($1.bottle.killedAt ?? .distantPast) }
        }
        r.deadSoldiers = gone(empties.filter { $0.exit.isEmpty })
        r.departed = gone(empties.filter { !$0.exit.isEmpty })
        return r
    }

    /// Search over name, brand, company, distillery, type and tasting notes.
    static func matches(_ e: ShelfEntry, _ query: String) -> Bool {
        let words = CatalogIndex.words(query)
        guard !words.isEmpty else { return true }
        let x = e.expr
        let hay = [x.name, e.brand?.name, e.company?.name, x.distillery, x.kind.label, x.nose, x.palate, x.finishNotes,
                   x.blurb, x.mashBill, x.finish, e.front.pick, e.front.barrel, x.batch, x.batch.map { Batches.code($0) }]
            .compactMap { $0 }
            .joined(separator: " ")
        let text = CatalogIndex.fold(hay)
        return words.allSatisfy { text.contains($0) }
    }

    static let blantons = Array("BLANTONS")

    /// The Blanton's stopper letters as an 8-character mask, '.' for missing.
    /// The S is the eighth letter; the second N (index 6) never counts on its own.
    static func blantonsMask(_ v: String) -> String {
        let s = Array(v.uppercased())
        if s.count == 8, s.enumerated().allSatisfy({ $0.element == "." || $0.element == blantons[$0.offset] }) {
            return String(s)
        }
        let have = Set(s.filter { "BLANTOS".contains($0) })
        return String(blantons.enumerated().map { have.contains($0.element) && $0.offset != 6 ? $0.element : "." })
    }
}

/// Ounces and levels, as the web app's shared/flavor.js and server do them.
enum PourMath {
    static let mlPerOz = 29.5735

    static func sizeOz(_ ml: Int) -> Double { Double(max(ml, 1)) / mlPerOz }

    /// How much of a bottle of `ml` a pour of `oz` takes, as a fraction of full.
    static func ozToFill(_ oz: Double, ml: Int) -> Double { oz / sizeOz(ml) }

    /// Ounces left in a bottle.
    static func ozLeft(_ b: BottleValue) -> Double { BarStore.levelOf(b) * sizeOz(b.sizeML) }

    static func ozLabel(_ oz: Double) -> String {
        let r = (oz * 4).rounded() / 4
        return r.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(r)) oz" : "\(r.formatted(.number.precision(.fractionLength(0...2)))) oz"
    }

    struct Refill: Equatable { var ml: Double; var targetFill: Double; var sourceFill: Double }

    /// Fill `target` up to `fill` from `source`; a source that runs dry stops it short.
    static func refill(target t: BottleValue, source s: BottleValue, to fill: Double) -> Refill {
        let lt = BarStore.levelOf(t), ls = BarStore.levelOf(s)
        let want = max(lt, min(1, max(0, fill)))
        let ml = min((want - lt) * Double(t.sizeML), ls * Double(s.sizeML))
        guard ml > 0 else { return Refill(ml: 0, targetFill: lt, sourceFill: ls) }
        return Refill(ml: ml, targetFill: min(1, lt + ml / Double(t.sizeML)), sourceFill: max(0, ls - ml / Double(s.sizeML)))
    }

    static let sizes: [Double] = [0.5, 1, 1.5, 2]
}
