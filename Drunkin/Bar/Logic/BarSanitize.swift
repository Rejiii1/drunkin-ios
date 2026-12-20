import Foundation

// Everything written to the bar store goes through these: from the UI, from a
// web-app export, or from another device. Strings are cleaned and capped,
// numbers clamped, ids kept to a safe alphabet.

enum BarLimits {
    static let id = 80
    static let tags = 20
    static let bottles = 5_000
    static let pours = 50_000
    static let wishes = 2_000
    static let flights = 500
    static let flightItems = 12
    static let catalog = 5_000
}

extension Sanitize {
    static func id(_ s: String) -> String {
        String(s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }.prefix(BarLimits.id))
    }

    static func hex(_ s: String?) -> String? {
        guard let s, s.count == 7, s.first == "#", s.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        return s.lowercased()
    }

    static func money(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v > 0, v < 1_000_000 else { return nil }
        return (v * 100).rounded() / 100
    }

    static func unit(_ v: Double) -> Double {
        guard v.isFinite else { return 1 }
        return (min(1, max(0, v)) * 1000).rounded() / 1000
    }

    static func rating10(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v >= 1, v <= 10 else { return nil }
        return (v * 2).rounded() / 2
    }

    static func date(_ d: Date?) -> Date? {
        guard let d, d.timeIntervalSince1970 > 0, d < Date().addingTimeInterval(366 * 86_400) else { return nil }
        return d
    }
}

extension LabelColors {
    func sanitized() -> LabelColors {
        LabelColors(bg: Sanitize.hex(bg), ink: Sanitize.hex(ink), accent: Sanitize.hex(accent), band: Sanitize.hex(band),
                    collar: Sanitize.hex(collar), nameInk: Sanitize.hex(nameInk), bandInk: Sanitize.hex(bandInk),
                    glass: Sanitize.hex(glass))
    }
}

extension LabelSpec {
    static let allowedKeys: Set<String> = ["style", "bg", "ink", "accent", "band", "bandInk", "nameInk", "collar", "tag",
                                           "glass", "series", "notes", "mark"]

    func sanitizedLabel() -> LabelSpec? {
        var out = LabelSpec()
        for (k, v) in self where LabelSpec.allowedKeys.contains(k) {
            switch v {
            case .bool(let b): out[k] = .bool(b)
            case .number(let n) where n.isFinite: out[k] = .number(n)
            case .string(let s):
                let clean = k == "style" ? Sanitize.id(s) : Sanitize.line(s, max: 60)
                if !clean.isEmpty { out[k] = .string(clean) }
            default: continue
            }
        }
        return out.isEmpty ? nil : out
    }
}

extension CompanyInfo {
    func sanitized() -> CompanyInfo {
        CompanyInfo(id: Sanitize.id(id), name: Sanitize.line(name, max: Limits.title), sort: sort.map { max(-9_999, min(9_999, $0)) })
    }
}

extension BrandInfo {
    func sanitized() -> BrandInfo {
        BrandInfo(id: Sanitize.id(id), company: Sanitize.id(company), name: Sanitize.line(name, max: Limits.title),
                  colors: colors?.sanitized(), cap: Sanitize.hex(cap), wax: wax, label: label?.sanitizedLabel())
    }
}

extension CollectionInfo {
    func sanitized() -> CollectionInfo {
        CollectionInfo(id: Sanitize.id(id), name: Sanitize.line(name, max: Limits.title),
                       blurb: blurb.map { Sanitize.line($0, max: 300) }, showcase: showcase,
                       company: company.map(Sanitize.id), items: items.prefix(200).map(Sanitize.id))
    }
}

extension ExpressionInfo {
    func sanitized() -> ExpressionInfo {
        var e = self
        e.id = Sanitize.id(id)
        e.brand = Sanitize.id(brand)
        e.name = Sanitize.line(name, max: Limits.title)
        e.type = SpiritKind(rawValue: type)?.rawValue ?? SpiritKind.other.rawValue
        e.proof = Sanitize.proof(proof)
        if let a = age, a.isFinite, a > 0, a <= 100 { e.age = (a * 100).rounded() / 100 } else { e.age = nil }
        e.mashBill = mashBill.map { Sanitize.line($0, max: 200) }
        e.distillery = distillery.map { Sanitize.line($0, max: Limits.title) }
        e.finish = finish.map { Sanitize.line($0, max: Limits.title) }
        e.msrp = Sanitize.money(msrp)
        e.marketValue = Sanitize.money(marketValue)
        e.tags = tags.map { Array($0.prefix(BarLimits.tags).map(Sanitize.id)) }
        e.shape = shape.map(Sanitize.id)
        e.liquid = Sanitize.hex(liquid)
        e.nose = nose.map { Sanitize.paragraph($0, max: 600) }
        e.palate = palate.map { Sanitize.paragraph($0, max: 600) }
        e.finishNotes = finishNotes.map { Sanitize.paragraph($0, max: 600) }
        e.blurb = blurb.map { Sanitize.paragraph($0, max: 600) }
        e.flavor = flavor.map { f in f.prefix(Flavor.axes.count).map { $0.isFinite ? min(5, max(0, $0)) : 2 } }
        e.flavorSource = flavorSource.map { Sanitize.id($0) }
        e.batch = batch.map { Sanitize.line($0, max: Limits.title) }
        e.needsCheck = needsCheck.map { Array($0.prefix(20).map { Sanitize.line($0, max: 40) }) }
        e.cap = Sanitize.hex(cap)
        e.colors = colors?.sanitized()
        e.series = series.map { Sanitize.line($0, max: 60) }
        e.sort = sort.map { max(-9_999, min(9_999, $0)) }
        e.myNose = myNose.map { Sanitize.paragraph($0, max: 1_000) }
        e.myPalate = myPalate.map { Sanitize.paragraph($0, max: 1_000) }
        e.myFinish = myFinish.map { Sanitize.paragraph($0, max: 1_000) }
        e.myTake = myTake.map { Sanitize.paragraph($0, max: 2_000) }
        e.buyAgain = buyAgain.flatMap { v in Flavor.buyAgain.contains { $0.key == v } ? v : nil }
        e.label = label?.sanitizedLabel()
        e.line = line.map(Sanitize.id).flatMap { $0.isEmpty ? nil : $0 }
        return e
    }
}

extension BottleValue {
    func sanitized() -> BottleValue {
        var b = self
        b.expressionID = Sanitize.id(expressionID)
        b.fill = Sanitize.unit(fill)
        if status == .sealed { b.fill = 1 }
        if status == .empty { b.fill = 0 }
        b.sizeML = min(max(sizeML, 50), 5_000)
        b.purchasedAt = Sanitize.date(purchasedAt)
        b.price = Sanitize.money(price)
        b.store = Sanitize.line(store, max: Limits.title)
        b.openedAt = Sanitize.date(openedAt)
        b.killedAt = Sanitize.date(killedAt)
        b.pick = Sanitize.line(pick, max: Limits.title)
        b.barrel = Sanitize.line(barrel, max: Limits.title)
        b.notes = Sanitize.paragraph(notes)
        b.exit = Flavor.exits.contains { $0.key == exit } ? exit : ""
        b.exitNote = Sanitize.line(exitNote, max: 200)
        b.exitPrice = Sanitize.money(exitPrice)
        b.batch = Sanitize.line(batch, max: 40)
        b.proof = proof.flatMap { $0.isFinite ? (min(200, max(40, $0)) * 10).rounded() / 10 : nil }
        b.age = age.flatMap { $0.isFinite && $0 >= 0 ? (min(80, $0) * 100).rounded() / 100 : nil }
        return b
    }
}

extension PourValue {
    func sanitized() -> PourValue {
        var p = self
        p.bottleID = bottleID.flatMap { UUID(uuidString: $0)?.uuidString }
        p.expressionID = expressionID.map(Sanitize.id)
        if pouredAt.timeIntervalSince1970 <= 0 || !pouredAt.timeIntervalSince1970.isFinite { p.pouredAt = Date() }
        p.oz = oz.isFinite ? min(16, max(0, oz)) : 1.5
        p.style = Flavor.styles.contains { $0.key == style } ? style : "neat"
        p.rating = Sanitize.rating10(rating)
        p.notes = Sanitize.paragraph(notes)
        p.tags = Array(tags.prefix(BarLimits.tags).map { Sanitize.line($0, max: 40) })
        p.flightID = flightID.flatMap { UUID(uuidString: $0)?.uuidString }
        p.cocktail = Sanitize.line(cocktail, max: Limits.title)
        p.place = Sanitize.line(place, max: Limits.title)
        p.personID = personID.flatMap { UUID(uuidString: $0)?.uuidString }
        p.mixID = mixID.map { Sanitize.line($0, max: 40) }
        return p
    }
}

extension WishValue {
    func sanitized() -> WishValue {
        var w = self
        w.expressionID = expressionID.map(Sanitize.id)
        w.name = Sanitize.line(name, max: Limits.title)
        w.brandName = Sanitize.line(brandName, max: Limits.title)
        w.targetPrice = Sanitize.money(targetPrice)
        w.seenPrice = Sanitize.money(seenPrice)
        w.notes = Sanitize.paragraph(notes, max: 1_000)
        w.sightings = sightings.prefix(100).map {
            Sighting(at: Sanitize.date($0.at), store: Sanitize.line($0.store, max: Limits.title),
                     price: Sanitize.money($0.price), note: Sanitize.line($0.note, max: 200))
        }
        w.foundAt = Sanitize.date(foundAt)
        w.createdAt = Sanitize.date(createdAt)
        return w
    }
}

extension FlightValue {
    func sanitized() -> FlightValue {
        var f = self
        f.name = Sanitize.line(name, max: Limits.title)
        f.theme = Sanitize.id(theme)
        f.items = Array(items.compactMap { UUID(uuidString: $0)?.uuidString }.prefix(BarLimits.flightItems))
        let keep = Set(f.items)
        f.notes = notes.filter { keep.contains($0.key) }.mapValues {
            FlightNote(rating: Sanitize.rating10($0.rating), notes: Sanitize.paragraph($0.notes, max: 1_000))
        }
        f.createdAt = Sanitize.date(createdAt)
        return f
    }
}
