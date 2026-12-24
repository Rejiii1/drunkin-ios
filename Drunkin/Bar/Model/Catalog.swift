import Foundation

// The catalog: companies, brands, expressions (a specific whiskey) and
// collections. A curated set ships in Resources/Catalog.json (newer ones are
// downloaded with their bottles: Store/BottleLibrary.swift); anything the
// user adds or edits is stored as a `BarCatalogEdit` and wins over the bundled
// entry with the same id. Brand colors only: no brand artwork ships.

struct LabelColors: Codable, Hashable {
    var bg: String?
    var ink: String?
    var accent: String?
    var band: String?
    var collar: String?
    var nameInk: String?
    var bandInk: String?
    var glass: String?
}

/// One value in a label design: the web app's label objects mix strings
/// (style, colors, series), a `glass` flag and the odd number.
enum LabelValue: Codable, Hashable {
    case string(String), bool(Bool), number(Double)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        }
    }

    var string: String? { if case .string(let s) = self { return s } else { return nil } }
}

/// A label design as the web app's painters read it: `style` picks the
/// painter, plus colors, `series`, `mark`, `notes`, `tag`, `glass`.
typealias LabelSpec = [String: LabelValue]

struct CompanyInfo: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var sort: Int?
}

struct BrandInfo: Codable, Identifiable, Hashable {
    var id: String
    var company: String
    var name: String
    var colors: LabelColors?
    var cap: String?
    var wax: Bool?
    var label: LabelSpec?
}

struct ExpressionInfo: Codable, Identifiable, Hashable {
    var id: String
    var brand: String
    var name: String
    var type: String = SpiritKind.bourbon.rawValue
    var proof: Double?
    var age: Double?
    var mashBill: String?
    var distillery: String?
    var finish: String?
    var msrp: Double?
    var marketValue: Double?
    var tags: [String]?
    var shape: String?
    var liquid: String?
    var nose: String?
    var palate: String?
    var finishNotes: String?
    var blurb: String?
    var flavor: [Double]?
    var flavorSource: String?
    var batch: String?
    var needsCheck: [String]?
    var cap: String?
    var colors: LabelColors?
    var series: String?
    var sort: Int?
    var myNose: String?
    var myPalate: String?
    var myFinish: String?
    var myTake: String?
    var buyAgain: String?
    var label: LabelSpec?
    /// Released in batches (Logic/Batches.swift): the line's base expression id
    /// (the base's own id on the base itself).
    var line: String?

    var kind: SpiritKind { SpiritKind(rawValue: type) ?? .other }
    var tagSet: Set<String> { Set(tags ?? []) }
    var flavorValues: [Double] {
        let f = flavor ?? []
        return (0..<Flavor.axes.count).map { $0 < f.count ? min(5, max(0, f[$0])) : 2 }
    }
}

struct CollectionInfo: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var blurb: String?
    var showcase: Bool?
    var company: String?
    var items: [String]
}

struct CatalogFile: Codable {
    var format = "drunkin.catalog"
    var version = 1
    var companies: [CompanyInfo] = []
    var brands: [BrandInfo] = []
    var expressions: [ExpressionInfo] = []
    var collections: [CollectionInfo] = []
}

enum Catalog {
    /// What the app lists: the newest catalog that came with the bottles (BottleLibrary).
    static var current: CatalogFile { BottleShelf.current.catalog }

    /// The one built into the app.
    static let bundled: CatalogFile = {
        guard let url = Bundle.main.url(forResource: "Catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(CatalogFile.self, from: data) else { return CatalogFile() }
        return file
    }()
}

enum SpiritKind: String, CaseIterable, Codable, Identifiable {
    case bourbon, wheated, rye, tennessee, light
    case americanSingleMalt = "american-single-malt"
    case american, scotch, canadian, irish, japanese, flavored
    case tequila, rum, gin, vodka, brandy, liqueur, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bourbon: "Bourbon"
        case .wheated: "Wheated Bourbon"
        case .rye: "Rye"
        case .tennessee: "Tennessee Whiskey"
        case .light: "Light Whiskey"
        case .americanSingleMalt: "American Single Malt"
        case .american: "American Whiskey"
        case .scotch: "Scotch"
        case .canadian: "Canadian Whisky"
        case .irish: "Irish Whiskey"
        case .japanese: "Japanese Whisky"
        case .flavored: "Flavored Whiskey"
        case .tequila: "Tequila / Mezcal"
        case .rum: "Rum"
        case .gin: "Gin"
        case .vodka: "Vodka"
        case .brandy: "Brandy / Cognac"
        case .liqueur: "Liqueur"
        case .other: "Other Spirit"
        }
    }

    var isWhiskey: Bool {
        switch self {
        case .flavored, .tequila, .rum, .gin, .vodka, .brandy, .liqueur, .other: false
        default: true
        }
    }
}

enum Flavor {
    struct Axis: Hashable { let key: String; let label: String; let hint: String }

    static let axes: [Axis] = [
        Axis(key: "sweet", label: "Sweet", hint: "caramel · vanilla · honey"),
        Axis(key: "fruit", label: "Fruit", hint: "cherry · orange · dried fruit"),
        Axis(key: "spice", label: "Spice", hint: "rye · pepper · cinnamon"),
        Axis(key: "oak", label: "Oak", hint: "tannin · leather · char"),
        Axis(key: "grain", label: "Grain", hint: "nutty · bready · cereal"),
        Axis(key: "dessert", label: "Dessert", hint: "toasted · chocolate · marshmallow"),
        Axis(key: "floral", label: "Floral", hint: "herbal · mint · bright"),
        Axis(key: "body", label: "Body", hint: "thick · oily · rich"),
    ]

    static func index(_ key: String) -> Int? { axes.firstIndex { $0.key == key } }

    static let tags: [(key: String, label: String)] = [
        ("bib", "Bottled in Bond"), ("single-barrel", "Single Barrel"), ("barrel-proof", "Barrel Proof"),
        ("barrel-entry-proof", "Barrel-Entry Proof"), ("finished", "Finished"), ("toasted", "Toasted"),
        ("store-pick", "Store Pick"), ("limited", "Limited"), ("craft", "Craft"), ("btac", "BTAC"),
        ("infinity", "Infinity Bottle"),
    ]

    /// The word for a 1-10 rating, the web app's scale: 7 is Very Good, 10 is Perfect.
    static let ratingWords = ["Fail", "Disgusting", "Poor", "Bad", "Sub-par", "Good (Average)", "Very Good", "Great", "Excellent", "Incredible", "Perfect"]
    static func ratingWord(_ r: Double) -> String { ratingWords[min(10, max(0, Int((r + 1e-6).rounded(.down))))] }

    static func tagLabel(_ key: String) -> String { tags.first { $0.key == key }?.label ?? key }

    struct Mood: Hashable, Identifiable {
        let key: String
        let label: String
        let emoji: String
        let weights: [String: Double]
        var proofMin: Double?
        var proofMax: Double?
        var id: String { key }
    }

    static let moods: [Mood] = [
        Mood(key: "sweet", label: "Sweet", emoji: "🍯", weights: ["sweet": 5, "dessert": 2]),
        Mood(key: "spicy", label: "Spicy", emoji: "🌶️", weights: ["spice": 5]),
        Mood(key: "fruity", label: "Fruity", emoji: "🍒", weights: ["fruit": 5]),
        Mood(key: "oaky", label: "Oaky", emoji: "🪵", weights: ["oak": 5, "body": 1]),
        Mood(key: "dessert", label: "Dessert", emoji: "🍫", weights: ["dessert": 5, "sweet": 2]),
        Mood(key: "nutty", label: "Nutty", emoji: "🥜", weights: ["grain": 5]),
        Mood(key: "bright", label: "Bright", emoji: "🌿", weights: ["floral": 4, "fruit": 2]),
        Mood(key: "easy", label: "Easy sipper", emoji: "🛋️", weights: ["sweet": 1], proofMax: 96),
        Mood(key: "big", label: "Big & hot", emoji: "🔥", weights: ["body": 4], proofMin: 110),
    ]

    static let styles: [(key: String, label: String)] = [
        ("neat", "Neat"), ("water", "Splash of water"), ("rocks", "Rocks"), ("cocktail", "Cocktail"),
    ]

    /// One-tap tasting notes for a pour, the web app's list.
    static let tastingTags: [String] = axes.map { $0.label.lowercased() } + [
        "caramel", "vanilla", "cherry", "cinnamon", "chocolate", "peanut", "orange", "honey", "pepper",
        "leather", "banana", "mint", "tobacco", "coffee", "maple",
    ]

    static let exits: [(key: String, label: String)] = [("gifted", "Gifted"), ("traded", "Traded"), ("sold", "Sold")]

    static let buyAgain: [(key: String, label: String)] = [
        ("yes", "Would buy again"), ("maybe", "Might buy again"), ("no", "Wouldn’t buy again"),
    ]

    /// Liquid color from age and proof: young and low is pale gold, old and
    /// high is deep mahogany. Same formula as the web app.
    static func liquidHex(_ e: ExpressionInfo?) -> String {
        if let l = e?.liquid, l.hasPrefix("#"), l.count == 7 { return l }
        let tags = e?.tagSet ?? []
        let age = e?.age ?? (tags.contains("barrel-proof") ? 9 : 6)
        let proof = e?.proof ?? 100
        let t = max(0, min(1, (age - 2) / 16 * 0.7 + (proof - 80) / 60 * 0.3 + (tags.contains("finished") ? 0.1 : 0)))
        let a = [240.0, 170, 70], b = [158.0, 66, 20]
        let c = zip(a, b).map { Int(($0 + ($1 - $0) * t).rounded()) }
        return String(format: "#%02x%02x%02x", c[0], c[1], c[2])
    }

    static func sizeLabel(_ ml: Int) -> String {
        ml >= 1000 ? "\((Double(ml) / 1000).formatted(.number.precision(.fractionLength(0...2)))) L" : "\(ml) ml"
    }

    static func proofLabel(_ p: Double?) -> String {
        guard let p else { return "?" }
        return p.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(p)) : String(format: "%.1f", p)
    }

    static func ageLabel(_ a: Double?) -> String {
        guard let a else { return "NAS" }
        return "\(a.formatted()) yr"
    }
}
