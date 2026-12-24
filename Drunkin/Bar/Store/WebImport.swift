import CoreData
import Foundation

/// Reads the self-hosted web app's `export.json` (Settings → Export) and
/// merges it into the bar. Re-importing the same file updates what came from
/// it (matched by the web app's numeric ids) instead of duplicating.
/// Photos aren't in the JSON export and are skipped.
struct WebExport: Decodable {
    /// A label object, read key by key: values that aren't a string, flag or
    /// number are dropped instead of failing the row.
    struct Label: Decodable {
        var spec: LabelSpec = [:]

        private struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            for k in c.allKeys.prefix(40) {
                if let v = try? c.decode(LabelValue.self, forKey: k) { spec[k.stringValue] = v }
            }
        }

        var colors: LabelColors {
            func s(_ k: String) -> String? { spec[k]?.string }
            return LabelColors(bg: s("bg"), ink: s("ink"), accent: s("accent"), band: s("band"), collar: s("collar"),
                               nameInk: s("nameInk"), bandInk: s("bandInk"), glass: nil)
        }

        var series: String? { spec["series"]?.string }
    }

    struct Company: Decodable { var id: String; var name: String; var sort: Int? }
    struct Brand: Decodable { var id: String; var companyId: String?; var name: String; var label: Label?; var cap: String?; var wax: Bool? }
    struct Expression: Decodable {
        var id: String, brandId: String?, name: String, type: String?
        var proof: Double?, age: Double?, mashBill: String?, distillery: String?, finish: String?
        var msrp: Double?, marketValue: Double?, tags: [String]?, shape: String?, label: Label?, cap: String?, liquid: String?
        var nose: String?, palate: String?, finishNotes: String?, blurb: String?, flavor: [Double]?, flavorSource: String?
        var needsCheck: [String]?, batch: String?, sort: Int?, line: String?
        var myNose: String?, myPalate: String?, myFinish: String?, myTake: String?, buyAgain: String?
    }
    struct Bottle: Decodable {
        var id: Int, expressionId: String, status: String?, fill: Double?, sizeMl: Int?
        var purchasedAt: String?, price: Double?, store: String?, openedAt: String?, killedAt: String?
        var pick: String?, barrel: String?, notes: String?, isDefault: Bool?
        var batch: String?, proof: Double?, age: Double?
        var exit: String?, exitNote: String?, exitPrice: Double?, createdAt: String?, photo: String?
    }
    struct Pour: Decodable {
        var id: Int, bottleId: Int?, expressionId: String?, pouredAt: String, oz: Double?, style: String?
        var rating: Double?, notes: String?, tags: [String]?, flightId: Int?, cocktail: String?
        var away: Bool?, place: String?, personId: Int?, mixId: Int?
    }
    struct Person: Decodable { var id: Int; var name: String; var hidden: Bool? }
    struct WebSighting: Decodable { var at: String?; var store: String?; var price: Double?; var note: String? }
    struct Wish: Decodable {
        var id: Int, expressionId: String?, name: String?, brandName: String?, priority: String?
        var targetPrice: Double?, seenPrice: Double?, notes: String?, foundAt: String?, createdAt: String?
        var sightings: Lossy<WebSighting>?
    }
    struct Note: Decodable { var rating: Double?; var notes: String? }
    struct Flight: Decodable {
        var id: Int, name: String?, theme: String?, blind: Bool?, revealed: Bool?, tasting: Bool?
        var items: [Int]?, notes: [String: Note]?, createdAt: String?
    }
    struct Collection: Decodable { var id: String; var name: String; var blurb: String?; var items: [String]?; var showcase: Bool?; var companyId: String? }
    struct Blend: Decodable { var bottleId: Int; var expressionId: String; var ml: Double; var at: String? }
    struct Settings: Decodable { var blantonsLetters: String?; var pantry: [String]? }

    var app: String?
    var companies: Lossy<Company>?
    var brands: Lossy<Brand>?
    var expressions: Lossy<Expression>?
    var bottles: Lossy<Bottle>?
    var pours: Lossy<Pour>?
    var people: Lossy<Person>?
    var wishlist: Lossy<Wish>?
    var flights: Lossy<Flight>?
    var collections: Lossy<Collection>?
    var blends: Lossy<Blend>?
    var settings: Settings?
}

/// An array that skips elements it can't read instead of failing the whole file.
struct Lossy<T: Decodable>: Decodable {
    var items: [T] = []
    var skipped = 0

    /// Decodes anything (it reads nothing), so a bad element is stepped over.
    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) {
                items.append(v)
            } else {
                skipped += 1
                if (try? c.decode(Skip.self)) == nil { break }
            }
        }
    }
}

enum WebImportError: LocalizedError {
    case notAnExport, tooBig

    var errorDescription: String? {
        switch self {
        case .notAnExport: "That isn't a Drunkin web app export. In the web app, use Settings → Export → JSON."
        case .tooBig: "That file is too big."
        }
    }
}

struct WebImportSummary: Equatable {
    var bottles = 0
    var pours = 0
    var wishes = 0
    var flights = 0
    var catalog = 0
    var skipped = 0
}

/// The web app writes dates as `YYYY-MM-DD`, SQLite `YYYY-MM-DD HH:MM:SS` (UTC)
/// or ISO 8601.
enum WebDate {
    // Making a formatter costs far more than using one, and an import reads thousands of dates.
    private static let isoFraction = iso([.withInternetDateTime, .withFractionalSeconds])
    private static let isoPlain = iso([.withInternetDateTime])
    private static let sqlite = format("yyyy-MM-dd HH:mm:ss", utc: true)
    private static let minutes = format("yyyy-MM-dd'T'HH:mm", utc: true)

    private static func iso(_ o: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = o
        return f
    }

    private static func format(_ s: String, utc: Bool) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc ? TimeZone(identifier: "UTC") : .current
        f.dateFormat = s
        return f
    }

    static func parse(_ s: String?) -> Date? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        // A bare date means that day, at noon local time (as the web app reads it).
        if s.count == 10, let d = day(s) { return d }
        return sqlite.date(from: s) ?? isoFraction.date(from: s) ?? isoPlain.date(from: s) ?? minutes.date(from: s) ?? day(s)
    }

    private static func day(_ s: String) -> Date? {
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, s.count == 10, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

extension BarStore {
    @discardableResult
    func importWebExport(_ raw: Data, photos: [String: Data] = [:]) throws -> WebImportSummary {
        guard raw.count <= 200_000_000 else { throw WebImportError.tooBig }
        guard let x = try? JSONDecoder().decode(WebExport.self, from: raw),
              x.app == nil || x.app == "drunkin",
              x.bottles != nil || x.expressions != nil, x.app != nil || x.companies != nil else { throw WebImportError.notAnExport }
        var sum = WebImportSummary()
        sum.skipped = [x.companies?.skipped, x.brands?.skipped, x.expressions?.skipped, x.bottles?.skipped, x.pours?.skipped,
                       x.people?.skipped, x.wishlist?.skipped, x.flights?.skipped, x.collections?.skipped, x.blends?.skipped]
            .compactMap { $0 }.reduce(0, +)
        let bundled = Catalog.bundled

        // Catalog: only what differs from the bundled catalog is stored.
        let bundledCompanies = Dictionary(bundled.companies.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in (x.companies?.items ?? []).prefix(BarLimits.catalog) {
            let v = CompanyInfo(id: c.id, name: c.name, sort: c.sort).sanitized()
            guard !v.id.isEmpty, bundledCompanies[v.id]?.sanitized() != v else { continue }
            saveCatalogQuietly(v, kind: "company"); sum.catalog += 1
        }
        let bundledBrands = Dictionary(bundled.brands.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for b in (x.brands?.items ?? []).prefix(BarLimits.catalog) {
            let v = BrandInfo(id: b.id, company: b.companyId ?? "other", name: b.name, colors: b.label?.colors, cap: b.cap,
                              wax: b.wax == true ? true : nil, label: b.label?.spec).sanitized()
            guard !v.id.isEmpty, bundledBrands[v.id]?.sanitized() != v else { continue }
            saveCatalogQuietly(v, kind: "brand"); sum.catalog += 1
        }
        let bundledExprs = Dictionary(bundled.expressions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in (x.expressions?.items ?? []).prefix(BarLimits.catalog) {
            var v = ExpressionInfo(
                id: e.id, brand: e.brandId ?? "other", name: e.name, type: e.type ?? "other", proof: e.proof, age: e.age,
                mashBill: e.mashBill.nonEmpty, distillery: e.distillery.nonEmpty, finish: e.finish.nonEmpty, msrp: e.msrp,
                marketValue: e.marketValue, tags: e.tags, shape: e.shape, liquid: e.liquid, nose: e.nose.nonEmpty,
                palate: e.palate.nonEmpty, finishNotes: e.finishNotes.nonEmpty, blurb: e.blurb.nonEmpty, flavor: e.flavor,
                flavorSource: e.flavorSource, batch: e.batch.nonEmpty, needsCheck: e.needsCheck, cap: e.cap,
                colors: e.label?.colors, series: e.label?.series, sort: e.sort, myNose: e.myNose.nonEmpty,
                myPalate: e.myPalate.nonEmpty, myFinish: e.myFinish.nonEmpty, myTake: e.myTake.nonEmpty,
                buyAgain: e.buyAgain.nonEmpty, label: e.label?.spec, line: e.line.nonEmpty
            ).sanitized()
            if v.tags?.isEmpty == true { v.tags = nil }
            if v.needsCheck?.isEmpty == true { v.needsCheck = nil }
            guard !v.id.isEmpty else { continue }
            // Exports from before batches had lines keep the catalog's.
            if v.line == nil { v.line = bundledExprs[v.id]?.line }
            if let b = bundledExprs[v.id], ExpressionInfo.sameFacts(b.sanitized(), v) { continue }
            saveCatalogQuietly(v, kind: "expression"); sum.catalog += 1
        }
        let bundledCollections = Dictionary(bundled.collections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in (x.collections?.items ?? []).prefix(BarLimits.catalog) {
            let v = CollectionInfo(id: c.id, name: c.name, blurb: c.blurb, showcase: c.showcase, company: c.companyId,
                                   items: c.items ?? []).sanitized()
            guard !v.id.isEmpty, bundledCollections[v.id]?.sanitized() != v else { continue }
            saveCatalogQuietly(v, kind: "collection"); sum.catalog += 1
        }

        // People, bottles, flights, pours, wishes: matched by legacy id.
        var personIDs: [Int: String] = [:]
        let people = legacyMap(BarPerson.self)
        for p in (x.people?.items ?? []).prefix(500) {
            let o = people[p.id] ?? insertQuietly(BarPerson.self)
            if o.uuid == nil { o.uuid = UUID() }
            o.legacyID = Int64(p.id)
            o.name = Sanitize.line(p.name, max: Limits.name)
            o.hidden = p.hidden ?? false
            personIDs[p.id] = o.uuid!.uuidString
        }

        var bottleIDs: [Int: String] = [:]
        let bottles = legacyMap(BarBottle.self)
        for b in (x.bottles?.items ?? []).prefix(BarLimits.bottles) {
            let o = bottles[b.id] ?? insertQuietly(BarBottle.self)
            var v = BottleValue(
                id: (o.uuid ?? UUID()).uuidString, legacyID: b.id, expressionID: b.expressionId,
                status: BottleState(rawValue: b.status ?? "") ?? .sealed, fill: b.fill ?? 1, sizeML: b.sizeMl ?? 750,
                purchasedAt: WebDate.parse(b.purchasedAt), price: b.price, store: b.store ?? "",
                openedAt: WebDate.parse(b.openedAt), killedAt: WebDate.parse(b.killedAt), pick: b.pick ?? "",
                barrel: b.barrel ?? "", notes: b.notes ?? "", isDefault: b.isDefault ?? false, exit: b.exit ?? "",
                exitNote: b.exitNote ?? "", exitPrice: b.exitPrice, createdAt: WebDate.parse(b.createdAt),
                batch: b.batch ?? "", proof: b.proof, age: b.age
            ).sanitized()
            v.updatedAt = Date()
            BarStore.apply(v, to: o)
            if let name = b.photo, let bytes = photos["photos/" + name] ?? photos[name], let jpeg = ImageTools.photoJPEG(from: bytes) {
                o.photo = jpeg
            }
            bottleIDs[b.id] = v.id
            sum.bottles += 1
        }

        var flightIDs: [Int: String] = [:]
        let flights = legacyMap(BarFlight.self)
        for f in (x.flights?.items ?? []).prefix(BarLimits.flights) {
            let o = flights[f.id] ?? insertQuietly(BarFlight.self)
            if o.uuid == nil { o.uuid = UUID() }
            var notes: [String: FlightNote] = [:]
            for (k, n) in f.notes ?? [:] {
                if let i = Int(k), let id = bottleIDs[i] { notes[id] = FlightNote(rating: n.rating, notes: n.notes ?? "") }
            }
            let v = FlightValue(
                id: o.uuid!.uuidString, legacyID: f.id, name: f.name ?? "Flight", theme: f.theme ?? "surprise",
                blind: f.blind ?? false, revealed: f.revealed ?? false, tasting: f.tasting ?? false,
                items: (f.items ?? []).compactMap { bottleIDs[$0] }, notes: notes, createdAt: WebDate.parse(f.createdAt)
            ).sanitized()
            o.legacyID = Int64(f.id)
            o.json = (try? BarJSON.encoder.encode(v)).map { String(decoding: $0, as: UTF8.self) }
            o.createdAt = v.createdAt
            flightIDs[f.id] = v.id
            sum.flights += 1
        }

        let pours = legacyMap(BarPour.self)
        for p in (x.pours?.items ?? []).prefix(BarLimits.pours) {
            let o = pours[p.id] ?? insertQuietly(BarPour.self)
            let v = PourValue(
                id: (o.uuid ?? UUID()).uuidString, legacyID: p.id, bottleID: p.bottleId.flatMap { bottleIDs[$0] },
                expressionID: p.expressionId, pouredAt: WebDate.parse(p.pouredAt) ?? Date(), oz: p.oz ?? 1.5,
                style: p.style ?? "neat", rating: p.rating, notes: p.notes ?? "", tags: p.tags ?? [],
                flightID: p.flightId.flatMap { flightIDs[$0] }, cocktail: p.cocktail ?? "", away: p.away ?? false,
                place: p.place ?? "", personID: p.personId.flatMap { personIDs[$0] }, mixID: p.mixId.map { "web-\($0)" }
            ).sanitized()
            BarStore.apply(v, to: o)
            sum.pours += 1
        }

        let wishes = legacyMap(BarWish.self)
        for w in (x.wishlist?.items ?? []).prefix(BarLimits.wishes) {
            let o = wishes[w.id] ?? insertQuietly(BarWish.self)
            let v = WishValue(
                id: (o.uuid ?? UUID()).uuidString, legacyID: w.id, expressionID: w.expressionId, name: w.name ?? "",
                brandName: w.brandName ?? "", priority: WishPriority(rawValue: w.priority ?? "") ?? .want,
                targetPrice: w.targetPrice, seenPrice: w.seenPrice, notes: w.notes ?? "",
                sightings: (w.sightings?.items ?? []).map { Sighting(at: WebDate.parse($0.at), store: $0.store ?? "", price: $0.price, note: $0.note ?? "") },
                foundAt: WebDate.parse(w.foundAt), createdAt: WebDate.parse(w.createdAt)
            ).sanitized()
            BarStore.apply(v, to: o)
            sum.wishes += 1
        }

        // Infinity bottles: replace what came from this export for each bottle.
        let importedBlendBottles = Set((x.blends?.items ?? []).compactMap { bottleIDs[$0.bottleId] })
        let r = NSFetchRequest<BarBlendPart>(entityName: "BarBlendPart")
        for o in (try? context.fetch(r)) ?? [] where importedBlendBottles.contains(o.bottleID ?? "") { context.delete(o) }
        for bl in (x.blends?.items ?? []).prefix(BarLimits.bottles) {
            guard let b = bottleIDs[bl.bottleId] else { continue }
            let o = insertQuietly(BarBlendPart.self)
            o.uuid = UUID()
            o.bottleID = b
            o.expressionID = Sanitize.id(bl.expressionId)
            o.ml = bl.ml.isFinite ? max(0, min(5_000, bl.ml)) : 0
            o.at = WebDate.parse(bl.at)
        }

        if let letters = x.settings?.blantonsLetters { setSettingQuietly("blantonsLetters", Derive.blantonsMask(letters)) }
        if let pantry = x.settings?.pantry {
            let known = Array(Set(pantry.filter { Cocktails.ingredientByID[$0] != nil }).sorted().prefix(200))
            if let d = try? BarJSON.encoder.encode(known) { setSettingQuietly("pantry", String(decoding: d, as: UTF8.self)) }
        }
        commit()
        return sum
    }

    private func legacyMap<T: NSManagedObject>(_ type: T.Type) -> [Int: T] {
        let r = NSFetchRequest<T>(entityName: String(describing: type))
        r.predicate = NSPredicate(format: "legacyID > 0")
        var out: [Int: T] = [:]
        for o in (try? context.fetch(r)) ?? [] {
            if let id = (o.value(forKey: "legacyID") as? Int64).map(Int.init) { out[id] = o }
        }
        return out
    }

    private func insertQuietly<T: NSManagedObject>(_ type: T.Type) -> T {
        NSEntityDescription.insertNewObject(forEntityName: String(describing: type), into: context) as! T
    }

    private func saveCatalogQuietly<T: Codable & Identifiable>(_ item: T, kind: String) where T.ID == String {
        guard let json = try? BarJSON.encoder.encode(item) else { return }
        let r = NSFetchRequest<BarCatalogEdit>(entityName: "BarCatalogEdit")
        r.predicate = NSPredicate(format: "kind == %@ AND key == %@", kind, item.id)
        let e = (try? context.fetch(r))?.first ?? insertQuietly(BarCatalogEdit.self)
        e.kind = kind
        e.key = item.id
        e.json = String(decoding: json, as: UTF8.self)
        e.removed = false
        e.updatedAt = Date()
    }

    private func setSettingQuietly(_ key: String, _ value: String) {
        let r = NSFetchRequest<BarSetting>(entityName: "BarSetting")
        r.predicate = NSPredicate(format: "key == %@", key)
        let o = (try? context.fetch(r))?.first ?? insertQuietly(BarSetting.self)
        o.key = key
        o.json = value
        o.updatedAt = Date()
    }
}

extension ExpressionInfo {
    /// Same facts and personal notes, ignoring fields the export can't express
    /// the same way (series text lives in the label there too).
    static func sameFacts(_ a: ExpressionInfo, _ b: ExpressionInfo) -> Bool {
        var x = a, y = b
        x.needsCheck = nil; y.needsCheck = nil
        x.flavorSource = nil; y.flavorSource = nil
        if x.tags?.isEmpty ?? true { x.tags = nil }
        if y.tags?.isEmpty ?? true { y.tags = nil }
        return x == y
    }
}

/// This app's own backup: everything in the bar, matched by id on import.
struct BarBackup: Codable {
    struct Edit: Codable { var kind: String; var key: String; var json: String; var removed: Bool }

    var format = "drunkin.ios-backup"
    var version = 1
    var exportedAt = Date()
    var edits: [Edit] = []
    var bottles: [BottleValue] = []
    var pours: [PourValue] = []
    var people: [PersonValue] = []
    var wishes: [WishValue] = []
    var flights: [FlightValue] = []
    var blends: [BlendValue] = []
    var blantonsLetters = ""
    // Added later, so older backups don't have them.
    var pantry: [String]?
    var cocktails: [Recipe]?
    var favorites: [String]?
    var defaultPour: Double?
    /// Your bottle photos (JPEG), by bottle id.
    var photos: [String: Data]?
}

extension BarStore {
    func exportData() throws -> Data {
        let r = NSFetchRequest<BarCatalogEdit>(entityName: "BarCatalogEdit")
        let edits = ((try? context.fetch(r)) ?? []).compactMap { e -> BarBackup.Edit? in
            guard let kind = e.kind, let key = e.key else { return nil }
            return BarBackup.Edit(kind: kind, key: key, json: e.json ?? "", removed: e.removed)
        }
        let d = data
        var backup = BarBackup(edits: edits, bottles: d.bottles, pours: d.pours, people: d.people, wishes: d.wishes,
                               flights: d.flights, blends: d.blends, blantonsLetters: d.blantonsLetters)
        backup.pantry = pantry.sorted()
        backup.cocktails = customCocktails
        backup.favorites = favoriteCocktails.sorted()
        backup.defaultPour = defaultPourOz
        var photos: [String: Data] = [:]
        for b in d.bottles where b.hasPhoto { photos[b.id] = photo(bottle: b.id) }
        backup.photos = photos
        return try BarJSON.encoder.encode(backup)
    }

    /// Imports either this app's backup or the web app's export.
    @discardableResult
    func importAny(_ raw: Data) throws -> WebImportSummary {
        if ZipReader.isZip(raw) {
            let files = (try? ZipReader.entries(raw) { $0.hasSuffix(".json") || $0.hasPrefix("photos/") }) ?? [:]
            let jsonName = files.keys.first { $0 == "drunkin.json" || $0.hasSuffix("/drunkin.json") } ?? files.keys.first { $0.hasSuffix(".json") }
            guard let jsonName, let json = files[jsonName] else { throw WebImportError.notAnExport }
            return try importWebExport(json, photos: files.filter { $0.key.hasPrefix("photos/") })
        }
        if let b = try? BarJSON.decoder.decode(BarBackup.self, from: raw), b.format == "drunkin.ios-backup" {
            guard b.version <= 1 else { throw WebImportError.notAnExport }
            return importBackup(b)
        }
        return try importWebExport(raw)
    }

    private func importBackup(_ b: BarBackup) -> WebImportSummary {
        var sum = WebImportSummary()
        for e in b.edits.prefix(BarLimits.catalog) where ["company", "brand", "expression", "collection"].contains(e.kind) {
            let key = Sanitize.id(e.key)
            guard !key.isEmpty else { continue }
            let r = NSFetchRequest<BarCatalogEdit>(entityName: "BarCatalogEdit")
            r.predicate = NSPredicate(format: "kind == %@ AND key == %@", e.kind, key)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarCatalogEdit", into: context) as! BarCatalogEdit
            o.kind = e.kind
            o.key = key
            o.json = String(e.json.prefix(50_000))
            o.removed = e.removed
            o.updatedAt = Date()
            sum.catalog += 1
        }
        for v in b.bottles.prefix(BarLimits.bottles) where UUID(uuidString: v.id) != nil {
            let r = NSFetchRequest<BarBottle>(entityName: "BarBottle")
            r.predicate = NSPredicate(format: "uuid == %@", UUID(uuidString: v.id)! as CVarArg)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarBottle", into: context) as! BarBottle
            BarStore.apply(v.sanitized(), to: o)
            if let raw = b.photos?[v.id], let jpeg = ImageTools.photoJPEG(from: raw) { o.photo = jpeg }
            sum.bottles += 1
        }
        for v in b.pours.prefix(BarLimits.pours) where UUID(uuidString: v.id) != nil {
            let r = NSFetchRequest<BarPour>(entityName: "BarPour")
            r.predicate = NSPredicate(format: "uuid == %@", UUID(uuidString: v.id)! as CVarArg)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarPour", into: context) as! BarPour
            BarStore.apply(v.sanitized(), to: o)
            sum.pours += 1
        }
        for v in b.wishes.prefix(BarLimits.wishes) where UUID(uuidString: v.id) != nil {
            let r = NSFetchRequest<BarWish>(entityName: "BarWish")
            r.predicate = NSPredicate(format: "uuid == %@", UUID(uuidString: v.id)! as CVarArg)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarWish", into: context) as! BarWish
            BarStore.apply(v.sanitized(), to: o)
            sum.wishes += 1
        }
        for v in b.people.prefix(500) where UUID(uuidString: v.id) != nil {
            let r = NSFetchRequest<BarPerson>(entityName: "BarPerson")
            r.predicate = NSPredicate(format: "uuid == %@", UUID(uuidString: v.id)! as CVarArg)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarPerson", into: context) as! BarPerson
            o.uuid = UUID(uuidString: v.id)
            o.legacyID = Int64(v.legacyID ?? 0)
            o.name = Sanitize.line(v.name, max: Limits.name)
            o.hidden = v.hidden
        }
        for v in b.flights.prefix(BarLimits.flights) where UUID(uuidString: v.id) != nil {
            let r = NSFetchRequest<BarFlight>(entityName: "BarFlight")
            r.predicate = NSPredicate(format: "uuid == %@", UUID(uuidString: v.id)! as CVarArg)
            let o = (try? context.fetch(r))?.first ?? NSEntityDescription.insertNewObject(forEntityName: "BarFlight", into: context) as! BarFlight
            let f = v.sanitized()
            o.uuid = UUID(uuidString: v.id)
            o.legacyID = Int64(f.legacyID ?? 0)
            o.json = (try? BarJSON.encoder.encode(f)).map { String(decoding: $0, as: UTF8.self) }
            o.createdAt = f.createdAt
            sum.flights += 1
        }
        let blendBottles = Set(b.blends.map(\.bottleID))
        let r = NSFetchRequest<BarBlendPart>(entityName: "BarBlendPart")
        for o in (try? context.fetch(r)) ?? [] where blendBottles.contains(o.bottleID ?? "") { context.delete(o) }
        for bl in b.blends.prefix(BarLimits.bottles) where UUID(uuidString: bl.bottleID) != nil {
            let o = NSEntityDescription.insertNewObject(forEntityName: "BarBlendPart", into: context) as! BarBlendPart
            o.uuid = UUID()
            o.bottleID = bl.bottleID
            o.expressionID = Sanitize.id(bl.expressionID)
            o.ml = bl.ml.isFinite ? max(0, min(5_000, bl.ml)) : 0
            o.at = Sanitize.date(bl.at)
        }
        if !b.blantonsLetters.isEmpty { setSettingQuietly("blantonsLetters", Derive.blantonsMask(b.blantonsLetters)) }
        if let have = b.pantry {
            setListQuietly("pantry", Array(Set(have).filter { Cocktails.ingredientByID[$0] != nil }.sorted().prefix(200)))
        }
        if let mine = b.cocktails {
            // Yours by the same id are replaced; others you've added since stay.
            var list = customCocktails
            for r in mine.prefix(200) {
                let others = Set(Cocktails.book.recipes.map(\.id) + list.filter { $0.id != r.id }.map(\.id))
                guard let c = Cocktails.clean(r, taken: others) else { continue }
                if let i = list.firstIndex(where: { $0.id == c.id }) { list[i] = c } else { list.append(c) }
            }
            setListQuietly("cocktails", Array(list.prefix(200)))
        }
        if let liked = b.favorites {
            setListQuietly("cocktailFavorites", Set(liked.prefix(1_000).map { Sanitize.id($0) }).union(favoriteCocktails).filter { !$0.isEmpty }.sorted())
        }
        if let oz = b.defaultPour, oz.isFinite { setSettingQuietly("defaultPour", String(min(4, max(0.25, oz)))) }
        commit()
        return sum
    }

    private func setListQuietly<T: Encodable>(_ key: String, _ list: [T]) {
        guard let d = try? BarJSON.encoder.encode(list) else { return }
        setSettingQuietly(key, String(decoding: d, as: UTF8.self))
    }
}
