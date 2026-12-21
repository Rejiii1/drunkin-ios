import Foundation

// Whiskeys released in batches (Stagg, the Antique Collection, Booker's, Elijah Craig
// Barrel Proof, Four Roses LE Small Batch, The Reveries Rare Release Rye…), as the web
// app's shared/batches.js. A line is one whiskey you add once: its base expression
// (`line` = its own id, no batch) and one expression per known batch (`line` = the
// base's id), each with its own proof, age, notes and label. A bottle goes on its
// batch's expression; a store pick, or a batch the catalog doesn't know yet, goes on
// the base with its own batch, proof and age.
enum Batches {
    /// "26 F", "Batch 26F", "25-B" → "26F" / "25B".
    static func code(_ s: String?) -> String {
        var t = (s ?? "").uppercased().trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("BATCH") { t = String(t.dropFirst(5)) }
        return String(t.unicodeScalars.filter { CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ").contains($0) }.map(Character.init))
    }

    /// Sort key: Elijah Craig's A/B/C + month + year codes (C925) sort by year, then letter.
    private static func key(_ code: String) -> String {
        let c = Array(code)
        if (4...5).contains(c.count), "ABC".contains(c[0]), c.dropFirst().allSatisfy(\.isNumber) {
            return String(c.suffix(2)) + String(c[0])
        }
        return code
    }

    /// Newest first. A code in a different style from the line's (Elijah Craig's old
    /// H-40 among the A/B/C codes) goes last rather than first.
    static func newestFirst(_ a: String?, _ b: String?) -> Bool {
        let ka = key(code(a)), kb = key(code(b))
        let da = ka.first?.isNumber ?? false, db = kb.first?.isNumber ?? false
        if da != db { return da }
        return kb.compare(ka, options: .numeric) == .orderedAscending
    }

    static func isBase(_ e: ExpressionInfo?) -> Bool { e?.line != nil && e?.line == e?.id }

    /// Not a batch of some line: the whiskeys you'd pick from a list.
    static func isListed(_ e: ExpressionInfo) -> Bool { e.line == nil || e.line == e.id }

    /// The batches of a line, newest first.
    static func of(_ expressions: [ExpressionInfo], base: String) -> [ExpressionInfo] {
        expressions.filter { $0.line == base && $0.id != base }.sorted { newestFirst($0.batch, $1.batch) }
    }

    /// A bottle's own batch, proof and age (a store pick, an unlisted batch) over its whiskey's.
    static func withBottle(_ e: ExpressionInfo, _ b: BottleValue?) -> ExpressionInfo {
        guard let b, !b.batch.isEmpty || b.proof != nil || b.age != nil else { return e }
        var x = e
        if !b.batch.isEmpty { x.batch = b.batch }
        if let p = b.proof { x.proof = p }
        if let a = b.age { x.age = a }
        return x
    }

    /// "2025" → "2025 release", "26C" → "Batch 26C", a cask number "1172" → "Cask 1172".
    static func name(_ batch: String) -> String {
        let t = batch.trimmingCharacters(in: .whitespaces)
        let digits = !t.isEmpty && t.allSatisfy(\.isNumber)
        if digits, t.count == 4, t.hasPrefix("19") || t.hasPrefix("20") { return "\(t) release" }
        let lower = t.lowercased()
        if lower.hasPrefix("batch") || lower.hasPrefix("cask") { return t }
        // a pick known by its name, not a number ("Nightfall")
        if !t.contains(where: \.isNumber), t.count > 4 { return t }
        if digits, t.count >= 3 { return "Cask \(t)" }
        return "Batch \(t)"
    }

    /// What a bottle is, in a few words: "Batch 26C", "Nestor pick · barrel 82".
    static func bottleText(_ e: ExpressionInfo?, _ b: BottleValue?) -> String {
        let pick = [b?.pick ?? "", (b?.barrel).map { $0.isEmpty ? "" : "barrel \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let batch = (b?.batch).flatMap { $0.isEmpty ? nil : $0 } ?? e?.batch ?? ""
        return [batch.isEmpty ? "" : name(batch), pick].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// A batch as the picker lists it: its own name where it has one ("The Eleventh
    /// Hour (Cask 1172)", "Barry's Batch (2025-01)", "Batch 26C"), else its batch
    /// ("2025 release", "Batch C925").
    static func label(_ e: ExpressionInfo, base: ExpressionInfo?) -> String {
        let batch = e.batch ?? ""
        var rest = e.name
        if let b = base?.name, !b.isEmpty, rest.lowercased().hasPrefix(b.lowercased()) { rest = String(rest.dropFirst(b.count)) }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ·-–,"))
        if rest.isEmpty || batch.isEmpty { return batch.isEmpty ? e.name : name(batch) }
        if code(rest) == code(batch) { return name(batch) }
        if code(rest).contains(code(batch)) { return rest }
        return "\(rest) · \(name(batch))"
    }

    /// Proof and age, for under a batch's name: "126.6 proof · 10 yr".
    static func figures(_ e: ExpressionInfo) -> String {
        [e.proof.map { "\(Flavor.proofLabel($0)) proof" }, e.age.map { Flavor.ageLabel($0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Proof range of some batches: "124.4" or "118.2–132.1".
    static func proofRange(_ xs: [ExpressionInfo]) -> String {
        let v = xs.compactMap(\.proof)
        guard let lo = v.min(), let hi = v.max() else { return "" }
        return lo == hi ? Flavor.proofLabel(lo) : "\(Flavor.proofLabel(lo))–\(Flavor.proofLabel(hi))"
    }

    // MARK: Picking a batch

    enum Choice: Hashable {
        case batch(String)  // a known batch's expression id
        case pick           // a store pick / single barrel, on the base
        case other          // a batch the catalog doesn't know (yet)
    }

    /// The batch picker's state, for a whiskey released in batches.
    struct Pick: Hashable {
        var base: String
        var choice: Choice = .pick
        var batch = ""
        var proof = ""
        var age = ""
    }

    /// The picker's starting value for a bottle, or for a whiskey picked in Add
    /// (a batch picked straight from search starts on that batch; the base on the
    /// batch the search named, a word like "26c", else the newest).
    /// A single-barrel line (The Reveries' single barrels by year): its entries
    /// are picks, each its own cask, listed by name rather than newest first.
    static func arePicks(_ base: ExpressionInfo?) -> Bool { base?.tags?.contains("single-barrel") ?? false }

    /// A line's entries as the picker lists them: batches newest first, picks by name.
    static func listed(_ all: [ExpressionInfo], base: ExpressionInfo?) -> [ExpressionInfo] {
        guard let base else { return [] }
        let list = of(all, base: base.id)
        guard arePicks(base) else { return list }
        return list.sorted { label($0, base: base).localizedStandardCompare(label($1, base: base)) == .orderedAscending }
    }

    static func start(_ e: ExpressionInfo?, bottle: BottleValue? = nil, all: [ExpressionInfo], search: String = "") -> Pick? {
        guard let e, let base = e.line else { return nil }
        let baseInfo = all.first { $0.id == base }
        if arePicks(baseInfo) {
            // Picks: the one named in the search, else "a pick not listed" with
            // its own cask number (there's no sensible pick to start on).
            var p = Pick(base: base, choice: .other)
            if let b = bottle {
                p.batch = b.batch
                p.proof = b.proof.map { Flavor.proofLabel($0) } ?? ""
                p.age = b.age.map { $0.formatted(.number.grouping(.never)) } ?? ""
            }
            if e.id != base {
                p.choice = .batch(e.id)
            } else if bottle == nil {
                let words = search.lowercased().split(separator: " ").map(String.init).filter { $0.count > 2 }
                let baseWords = Set((baseInfo?.name ?? "").lowercased().split(separator: " ").map(String.init))
                let wanted = words.filter { !baseWords.contains($0) && $0 != "reveries" && $0 != "the" }
                if !wanted.isEmpty, let hit = of(all, base: base).first(where: { x in
                    let l = label(x, base: baseInfo).lowercased()
                    return wanted.allSatisfy { l.contains($0) }
                }) { p.choice = .batch(hit.id) }
            }
            return p
        }
        var p = Pick(base: base)
        if let b = bottle {
            p.batch = b.batch
            p.proof = b.proof.map { Flavor.proofLabel($0) } ?? ""
            p.age = b.age.map { $0.formatted(.number.grouping(.never)) } ?? ""
        }
        if e.id != base {
            p.choice = .batch(e.id)
        } else if let b = bottle {
            p.choice = b.batch.isEmpty ? .pick : .other
        } else {
            let batches = of(all, base: base)
            let words = search.split(separator: " ").map { code(String($0)) }.filter { $0.count > 1 }
            p.choice = (batches.first { words.contains(code($0.batch)) } ?? batches.first).map { .batch($0.id) } ?? .pick
        }
        return p
    }

    /// Which expression the bottle goes on, and its own figures.
    static func apply(_ p: Pick?, to b: inout BottleValue, all: [ExpressionInfo]) {
        guard let p else { return }
        let num: (String) -> Double? = { Double($0.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
        switch p.choice {
        case .batch(let id):
            b.expressionID = id; b.batch = ""; b.proof = nil; b.age = nil
        case .other:
            let typed = code(p.batch)
            if !typed.isEmpty, let hit = of(all, base: p.base).first(where: { code($0.batch) == typed }) {
                b.expressionID = hit.id; b.batch = ""
            } else {
                b.expressionID = p.base; b.batch = p.batch.trimmingCharacters(in: .whitespaces)
            }
            b.proof = num(p.proof); b.age = num(p.age)
        case .pick:
            b.expressionID = p.base; b.batch = ""; b.proof = num(p.proof); b.age = num(p.age)
        }
    }

    // MARK: Placing bottles

    /// Bottles on a line's base whose batch (or a pick that is a batch code: "26C")
    /// the catalog knows go on that batch's expression. Returns (bottle id, new
    /// expression id, whether the pick was the batch).
    static func placements(_ expressions: [ExpressionInfo], _ bottles: [BottleValue]) -> [(bottle: String, to: String, byPick: Bool)] {
        var known: [String: [String: String]] = [:]
        for e in expressions {
            guard let line = e.line, e.id != line else { continue }
            let c = code(e.batch)
            guard !c.isEmpty else { continue }
            known[line, default: [:]][c] = e.id
        }
        guard !known.isEmpty else { return [] }
        var out: [(bottle: String, to: String, byPick: Bool)] = []
        for b in bottles {
            guard let batches = known[b.expressionID] else { continue }
            if !code(b.pick).isEmpty, let to = batches[code(b.pick)] { out.append((bottle: b.id, to: to, byPick: true)) }
            else if !code(b.batch).isEmpty, let to = batches[code(b.batch)] { out.append((bottle: b.id, to: to, byPick: false)) }
        }
        return out
    }

    /// Bases that were one batch before their line existed: a bottle added
    /// before the line arrived (`until`) was that batch.
    static let formerBatch: [String: (batch: String, until: Date)] = {
        let staggLines = Date(timeIntervalSince1970: 1_797_764_400) // 2026-12-20 11:00 UTC
        let reveriesLines = Date(timeIntervalSince1970: 1_797_796_800) // 2026-12-20 20:00 UTC
        return [
            "stagg": ("25B", staggLines),
            "elijah-craig-barrel-proof": ("H-40", staggLines),
            "the-reveries-raven": ("VI", reveriesLines),
            "the-reveries-the-deep": ("2", reveriesLines),
            "the-reveries-dread": ("1", reveriesLines),
            "the-reveries-murder-of-crows": ("1", reveriesLines),
        ]
    }()
}
