import Foundation

/// Value copy of a shelf bottle. Pure logic, files and tests work on these,
/// never on Core Data objects.
struct BottleFacts: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var distillery = ""
    var type: SpiritType = .bourbon
    var proof: Double?
    var ageYears: Double?
    var sizeML = 750
    var fill = 1.0
    var status: BottleStatus = .sealed
    var rating: Int?
    var price: Double?
    var store = ""
    var notes = ""
    var liquidHex = ""
    var createdAt: Date?
    var openedAt: Date?
    var finishedAt: Date?
    var updatedAt: Date?

    var displayName: String { name.isEmpty ? "Unnamed bottle" : name }

    /// Bottles with the same name and distillery are the same pour; extra
    /// sealed ones are backups.
    var matchKey: String {
        let n = name.lowercased().filter { $0.isLetter || $0.isNumber }
        let d = distillery.lowercased().filter { $0.isLetter || $0.isNumber }
        return "\(n)|\(d)"
    }

    var isOnShelf: Bool { status != .finished }
    var isLow: Bool { status == .open && fill <= ShelfRules.lowFill }
}

struct WishFacts: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var distillery = ""
    var type: SpiritType = .bourbon
    var priority: WishPriority = .want
    var notes = ""
    var createdAt: Date?

    var displayName: String { name.isEmpty ? "Unnamed" : name }
}

enum ShelfRules {
    static let lowFill = 0.2
    static let fillStep = 0.05
    static let bottleLimit = 2_000
    static let wishLimit = 1_000

    /// Rounds to the slider step and clamps to 0...1.
    static func snapFill(_ v: Double) -> Double {
        guard v.isFinite else { return 1 }
        let snapped = (v / fillStep).rounded() * fillStep
        return min(1, max(0, (snapped * 100).rounded() / 100))
    }

    /// Applies a status change, keeping fill and dates consistent.
    static func setStatus(_ status: BottleStatus, on b: BottleFacts, now: Date = Date()) -> BottleFacts {
        var b = b
        switch status {
        case .sealed:
            b.fill = 1
            b.openedAt = nil
            b.finishedAt = nil
        case .open:
            if b.status == .finished || b.fill <= 0 { b.fill = max(b.fill, fillStep) }
            b.openedAt = b.openedAt ?? now
            b.finishedAt = nil
        case .finished:
            b.fill = 0
            b.openedAt = b.openedAt ?? now
            b.finishedAt = now
        }
        b.status = status
        b.updatedAt = now
        return b
    }

    /// Applies a new fill level. A sealed bottle that's moved below full is
    /// opened; a bottle moved to zero stays open until the user marks it finished.
    static func setFill(_ fill: Double, on b: BottleFacts, now: Date = Date()) -> BottleFacts {
        var b = b
        b.fill = snapFill(fill)
        if b.status == .sealed && b.fill < 1 {
            b.status = .open
            b.openedAt = b.openedAt ?? now
        }
        b.updatedAt = now
        return b
    }
}

/// One line on the shelf: the bottle in front (the open one if there is one)
/// and how many sealed backups of the same thing are behind it.
struct ShelfLine: Identifiable, Hashable {
    var front: BottleFacts
    var backups: [BottleFacts]
    var id: UUID { front.id }
}

struct ShelfSummary: Equatable {
    var open = 0
    var sealed = 0
    var finished = 0
    var low = 0
    var types = 0
}

enum Shelf {
    static func lines(_ bottles: [BottleFacts]) -> [ShelfLine] {
        let groups = Dictionary(grouping: bottles.filter(\.isOnShelf), by: \.matchKey)
        var out: [ShelfLine] = []
        for (_, group) in groups {
            let sorted = group.sorted(by: frontOrder)
            out.append(ShelfLine(front: sorted[0], backups: Array(sorted.dropFirst())))
        }
        return out.sorted {
            let a = $0.front.displayName.localizedLowercase, b = $1.front.displayName.localizedLowercase
            return a == b ? $0.front.id.uuidString < $1.front.id.uuidString : a < b
        }
    }

    /// Open bottles first (emptiest first, so you finish one before opening
    /// another), then sealed, oldest first.
    private static func frontOrder(_ a: BottleFacts, _ b: BottleFacts) -> Bool {
        if (a.status == .open) != (b.status == .open) { return a.status == .open }
        if a.status == .open && a.fill != b.fill { return a.fill < b.fill }
        let ac = a.createdAt ?? .distantPast, bc = b.createdAt ?? .distantPast
        return ac == bc ? a.id.uuidString < b.id.uuidString : ac < bc
    }

    static func summary(_ bottles: [BottleFacts]) -> ShelfSummary {
        var s = ShelfSummary()
        for b in bottles {
            switch b.status {
            case .open: s.open += 1
            case .sealed: s.sealed += 1
            case .finished: s.finished += 1
            }
            if b.isLow { s.low += 1 }
        }
        s.types = Set(bottles.filter(\.isOnShelf).map(\.type)).count
        return s
    }

    /// Wishlist entries that match something now on the shelf.
    static func found(_ wishes: [WishFacts], in bottles: [BottleFacts]) -> Set<UUID> {
        let keys = Set(bottles.filter(\.isOnShelf).map(\.matchKey))
        return Set(wishes.filter { w in
            keys.contains(BottleFacts(name: w.name, distillery: w.distillery).matchKey)
        }.map(\.id))
    }
}

// MARK: Picker

/// "What should I open?" Phrased as discovery, never quantity.
enum PickMood: String, CaseIterable, Identifiable {
    case favorite, forgotten, crackNew, surprise
    var id: String { rawValue }

    var label: String {
        switch self {
        case .favorite: "An old favorite"
        case .forgotten: "Something I've ignored"
        case .crackNew: "Crack something new"
        case .surprise: "Surprise me"
        }
    }
}

enum ProofBand: String, CaseIterable, Identifiable {
    case any, easy, middle, bold
    var id: String { rawValue }

    var label: String {
        switch self {
        case .any: "Any proof"
        case .easy: "Easy (under 95)"
        case .middle: "Middle (95 to 110)"
        case .bold: "Bold (over 110)"
        }
    }

    func contains(_ proof: Double?) -> Bool {
        guard self != .any else { return true }
        guard let proof else { return false }
        switch self {
        case .any: return true
        case .easy: return proof < 95
        case .middle: return proof >= 95 && proof <= 110
        case .bold: return proof > 110
        }
    }
}

struct PickOptions: Equatable {
    var mood: PickMood = .surprise
    var type: SpiritType?
    var proof: ProofBand = .any
}

struct Pick: Identifiable, Equatable {
    var bottle: BottleFacts
    var reason: String
    var id: UUID { bottle.id }
}

enum BottlePicker {
    /// Ranked suggestions from bottles on the shelf. `seed` makes "Surprise me"
    /// repeatable in tests; pass a random one in the app.
    static func pick(from bottles: [BottleFacts], options: PickOptions, now: Date = Date(), seed: UInt64, limit: Int = 3) -> [Pick] {
        var pool = Shelf.lines(bottles).map(\.front)
        if let t = options.type { pool = pool.filter { $0.type == t } }
        pool = pool.filter { options.proof.contains($0.proof) }
        if options.mood == .crackNew { pool = pool.filter { $0.status == .sealed } }
        guard !pool.isEmpty else { return [] }

        var rng = SplitMix64(seed: seed)
        let jitter = Dictionary(pool.map { ($0.id, Double(rng.next() % 1000) / 1000) }, uniquingKeysWith: { a, _ in a })

        func score(_ b: BottleFacts) -> Double {
            let j = jitter[b.id] ?? 0
            switch options.mood {
            case .favorite:
                return Double(b.rating ?? 0) * 10 + (b.status == .open ? 2 : 0) + j
            case .forgotten:
                let last = b.updatedAt ?? b.openedAt ?? b.createdAt ?? now
                let days = max(0, now.timeIntervalSince(last) / 86_400)
                return days + (b.status == .open ? 30 : 0) + j
            case .crackNew:
                let age = max(0, now.timeIntervalSince(b.createdAt ?? now) / 86_400)
                return age + j
            case .surprise:
                return j
            }
        }

        let scored: [(bottle: BottleFacts, score: Double)] = pool.map { ($0, score($0)) }
        let ranked = scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.bottle.id.uuidString < b.bottle.id.uuidString
        }
        var picks: [Pick] = []
        for entry in ranked.prefix(limit) {
            picks.append(Pick(bottle: entry.bottle, reason: reason(for: entry.bottle, mood: options.mood, now: now)))
        }
        return picks
    }

    static func reason(for b: BottleFacts, mood: PickMood, now: Date) -> String {
        switch mood {
        case .favorite:
            if let r = b.rating { return "You rated it \(r) of 5." }
            return "Not rated yet. Time to decide."
        case .forgotten:
            let last = b.updatedAt ?? b.openedAt ?? b.createdAt ?? now
            let days = Int(max(0, now.timeIntervalSince(last) / 86_400))
            return days >= 2 ? "Untouched for \(days) days." : "Give it another look."
        case .crackNew:
            return "Still sealed."
        case .surprise:
            return b.status == .open ? "Already open." : "Sealed. Your call."
        }
    }
}

/// Small deterministic PRNG so picks are testable.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
