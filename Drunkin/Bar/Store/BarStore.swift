import CoreData
import Foundation
import Observation

/// All bar reads and writes. Views read `data` and `shelf` (value copies,
/// rebuilt whenever the store changes, including changes synced from iCloud)
/// and call the write methods.
@MainActor
@Observable
final class BarStore {
    let persistence: BarPersistence
    var context: NSManagedObjectContext { persistence.context }
    @ObservationIgnored private var observer: NSObjectProtocol?

    private(set) var data = BarData()
    private(set) var shelf = ShelfResult()
    /// Pantry, your recipes and favorites, read once per reload.
    private(set) var pantry: Set<String> = []
    private(set) var customCocktails: [Recipe] = []
    private(set) var favoriteCocktails: Set<String> = []

    /// Set when a save didn't take, for the app to say so (RootView).
    var saveError: String?

    /// Lookups built with each snapshot, so rows and pages don't scan every pour.
    @ObservationIgnored private var mixPartsByLead: [String: [PourValue]] = [:]
    @ObservationIgnored private var bottlesByExpression: [String: [BottleValue]] = [:]
    @ObservationIgnored private var entryByExpression: [String: ShelfEntry] = [:]
    @ObservationIgnored private var menuCache: [MenuItem]?
    @ObservationIgnored private var suggestionCache: [String: [CocktailSuggestion]] = [:]
    @ObservationIgnored private var catalogIndexCache: CatalogIndex?
    /// Every setting, read with the snapshot (`setting` used to fetch each time).
    private var settings: [String: String] = [:]

    init(persistence: BarPersistence) {
        self.persistence = persistence
        reload()
        placeBatches()
        observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: persistence.context, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.changed(note) }
        }
    }

    static let shared = BarStore(persistence: .shared)

    var syncsWithICloud: Bool { persistence.mode == .iCloud }

    // MARK: Snapshot

    /// The kinds of record that changed since `data` was last built. Only
    /// those are read again: logging a pour doesn't merge the whole catalog.
    @ObservationIgnored private var dirty = Set<String>()
    @ObservationIgnored private var reloadPending = false
    private static let kinds: Set<String> = ["BarCatalogEdit", "BarBottle", "BarPour", "BarPerson", "BarWish", "BarFlight", "BarBlendPart", "BarSetting"]

    /// Our own writes land here too, but `commit` has read them back by the
    /// time the delayed reload runs, which then has nothing to do.
    private func changed(_ note: Notification) {
        let info = note.userInfo ?? [:]
        if info[NSInvalidatedAllObjectsKey] != nil {
            dirty = Self.kinds
        } else {
            for key in [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey, NSRefreshedObjectsKey, NSInvalidatedObjectsKey] {
                for o in info[key] as? Set<NSManagedObject> ?? [] { if let n = o.entity.name { dirty.insert(n) } }
            }
        }
        if !dirty.isEmpty { scheduleReload() }
    }

    /// iCloud imports arrive as bursts of small saves; rebuild once per burst,
    /// so the 3D bar isn't handed a new bar dozens of times a second.
    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            guard !self.dirty.isEmpty else { return }
            self.reload(self.dirty)
        }
    }

    func reload() { reload(Self.kinds) }

    /// New bottles arrived (BottleLibrary).
    func catalogChanged() {
        reload(["BarCatalogEdit"])
        placeBatches()
    }

    private func reload(_ kinds: Set<String>) {
        dirty.subtract(kinds)
        var d = data
        if kinds.contains("BarCatalogEdit") { readCatalog(into: &d) }
        if kinds.contains("BarBottle") {
            // A fixed order: Core Data promises none, and the shelf (and the
            // room saved for it) shouldn't shuffle between launches.
            d.bottles = fetch(BarBottle.self).map(BarStore.value).sorted {
                let a = $0.createdAt ?? .distantPast, b = $1.createdAt ?? .distantPast
                return a != b ? a < b : $0.id < $1.id
            }
        }
        if kinds.contains("BarPour") {
            d.pours = fetch(BarPour.self).map(BarStore.value).sorted { $0.pouredAt != $1.pouredAt ? $0.pouredAt > $1.pouredAt : $0.id < $1.id }
        }
        if kinds.contains("BarPerson") { d.people = fetch(BarPerson.self).map(BarStore.value).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        if kinds.contains("BarWish") {
            d.wishes = fetch(BarWish.self).map(BarStore.value).sorted {
                let a = $0.createdAt ?? .distantPast, b = $1.createdAt ?? .distantPast
                return a != b ? a > b : $0.id < $1.id
            }
        }
        if kinds.contains("BarFlight") {
            d.flights = fetch(BarFlight.self).compactMap(BarStore.value).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
        if kinds.contains("BarBlendPart") { d.blends = fetch(BarBlendPart.self).map(BarStore.value) }
        if kinds.contains("BarSetting") {
            var newest: [String: BarSetting] = [:]
            for o in fetch(BarSetting.self) {
                guard let k = o.key else { continue }
                if let n = newest[k], (n.updatedAt ?? .distantPast) >= (o.updatedAt ?? .distantPast) { continue }
                newest[k] = o
            }
            settings = newest.compactMapValues(\.json)
            d.blantonsLetters = Derive.blantonsMask(settings["blantonsLetters"] ?? "")
            let shelfItems = Set(jsonSetting("pantry", [String].self) ?? [])
            if shelfItems != pantry { pantry = shelfItems }
            let mine = jsonSetting("cocktails", [Recipe].self) ?? []
            if mine != customCocktails { customCocktails = mine }
            let liked = Set(jsonSetting("cocktailFavorites", [String].self) ?? [])
            if liked != favoriteCocktails { favoriteCocktails = liked }
        }
        menuCache = nil
        suggestionCache.removeAll()
        // A setting (a favorite, the pantry) changes nothing else on screen.
        if kinds == ["BarSetting"], d.blantonsLetters == data.blantonsLetters { return }
        d.revision = data.revision + 1
        d.reindex(catalog: kinds.contains("BarCatalogEdit"))
        if kinds.contains("BarCatalogEdit") { catalogIndexCache = nil }
        mixPartsByLead = Dictionary(grouping: d.pours.filter { $0.mixID != nil }, by: { $0.mixID ?? "" })
        bottlesByExpression = Dictionary(grouping: d.bottles, by: \.expressionID)
        if !kinds.isDisjoint(with: ["BarCatalogEdit", "BarBottle", "BarPour"]) {
            let s = Derive.shelf(d)
            entryByExpression = Dictionary(s.entries.map { ($0.expr.id, $0) }, uniquingKeysWith: { a, _ in a })
            data = d
            shelf = s
        } else {
            data = d
        }
    }

    private func readCatalog(into d: inout BarData) {
        let edits = fetch(BarCatalogEdit.self)
        let catalog = Catalog.current
        d.companies = BarStore.merge(catalog.companies, edits, kind: "company")
        // Edits saved before label designs were kept (1.1.x imports) have no
        // `label`: they keep the bundled design instead of drawing a plain one.
        let bundledBrandLabels = Dictionary(catalog.brands.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        let bundledExprDesign = Dictionary(catalog.expressions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        d.brands = BarStore.merge(catalog.brands, edits, kind: "brand").map { b in
            var b = b
            if b.label == nil { b.label = bundledBrandLabels[b.id] ?? nil }
            return b
        }
        d.expressions = BarStore.merge(catalog.expressions, edits, kind: "expression").map { e in
            var e = e
            // Edits saved before batches had lines keep the catalog's line.
            if e.line == nil { e.line = bundledExprDesign[e.id]?.line }
            guard e.label == nil, let base = bundledExprDesign[e.id] else { return e }
            e.label = base.label
            if e.shape == nil { e.shape = base.shape }
            if e.cap == nil { e.cap = base.cap }
            return e
        }
        d.collections = BarStore.merge(catalog.collections, edits, kind: "collection")
    }

    /// The shelf entry of a whiskey you have.
    func entry(_ exprID: String) -> ShelfEntry? { entryByExpression[exprID] }

    /// Every bottle of a whiskey, finished ones included.
    func bottles(of exprID: String) -> [BottleValue] { bottlesByExpression[exprID] ?? [] }

    /// Every drink against your shelf and pantry, worked out once per change to
    /// the bar (it's the heaviest sum in the app) however often it's drawn.
    var cocktailMenu: [MenuItem] {
        let entries = shelf.entries, recipes = allCocktails, have = pantry, liked = favoriteCocktails
        if let m = menuCache { return m }
        let m = Cocktails.menu(entries, pantry: have, recipes: recipes, favorites: liked)
        menuCache = m
        return m
    }

    /// Drinks this bottle is good in, best first.
    func cocktails(for entry: ShelfEntry) -> [CocktailSuggestion] {
        let entries = shelf.entries, recipes = allCocktails, have = pantry, liked = favoriteCocktails
        if let c = suggestionCache[entry.id] { return c }
        let c = Cocktails.recipes(for: entry, pantry: have, entries: entries, recipes: recipes, favorites: liked)
        suggestionCache[entry.id] = c
        return c
    }

    /// The catalog in name order with its search text, for the add screens.
    var catalogIndex: CatalogIndex {
        let d = data
        if let c = catalogIndexCache { return c }
        let c = CatalogIndex(d)
        catalogIndexCache = c
        return c
    }

    private static func merge<T: Codable & Identifiable>(_ bundled: [T], _ edits: [BarCatalogEdit], kind: String) -> [T] where T.ID == String {
        var byID: [String: T] = [:]
        var order: [String] = []
        for x in bundled where byID[x.id] == nil { byID[x.id] = x; order.append(x.id) }
        let mine = edits.filter { $0.kind == kind }.sorted { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }
        for e in mine {
            guard let key = e.key, !key.isEmpty else { continue }
            if e.removed { byID[key] = nil; continue }
            guard let json = e.json, let x = try? BarJSON.decoder.decode(T.self, from: Data(json.utf8)), x.id == key else { continue }
            if byID[key] == nil { order.append(key) }
            byID[key] = x
        }
        return order.compactMap { byID[$0] }
    }

    private func fetch<T: NSManagedObject>(_ type: T.Type) -> [T] {
        let name = String(describing: type)
        return (try? context.fetch(NSFetchRequest<T>(entityName: name))) ?? []
    }

    private func object<T: NSManagedObject>(_ type: T.Type, uuid: String) -> T? {
        guard let u = UUID(uuidString: uuid) else { return nil }
        let r = NSFetchRequest<T>(entityName: String(describing: type))
        r.predicate = NSPredicate(format: "uuid == %@", u as CVarArg)
        r.fetchLimit = 1
        return try? context.fetch(r).first
    }

    private func insert<T: NSManagedObject>(_ type: T.Type) -> T {
        NSEntityDescription.insertNewObject(forEntityName: String(describing: type), into: context) as! T
    }

    // MARK: Catalog

    func saveCatalog<T: Codable & Identifiable>(_ item: T, kind: String) where T.ID == String {
        guard let json = try? BarJSON.encoder.encode(item) else { return }
        let r = NSFetchRequest<BarCatalogEdit>(entityName: "BarCatalogEdit")
        r.predicate = NSPredicate(format: "kind == %@ AND key == %@", kind, item.id)
        let existing = (try? context.fetch(r)) ?? []
        let e = existing.first ?? insert(BarCatalogEdit.self)
        for extra in existing.dropFirst() { context.delete(extra) }
        e.kind = kind
        e.key = item.id
        e.json = String(decoding: json, as: UTF8.self)
        e.removed = false
        e.updatedAt = Date()
        commit()
    }

    func save(_ e: ExpressionInfo) { saveCatalog(e.sanitized(), kind: "expression") }
    func save(_ b: BrandInfo) { saveCatalog(b, kind: "brand") }
    func save(_ c: CompanyInfo) { saveCatalog(c, kind: "company") }
    func save(_ c: CollectionInfo) { saveCatalog(c, kind: "collection") }

    /// A new expression id from its name that doesn't collide with the catalog.
    func newExpressionID(brand: String, name: String) -> String {
        let base = BarStore.slug("\(brand) \(name)")
        var id = base.isEmpty ? "bottle" : base
        var n = 2
        while data.expressionByID[id] != nil { id = "\(base)-\(n)"; n += 1 }
        return id
    }

    static func slug(_ s: String) -> String {
        let lowered = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out = ""
        var dash = false
        for ch in lowered {
            if ch.isLetter || ch.isNumber, ch.isASCII { out.append(ch); dash = false } else if !dash && !out.isEmpty { out.append("-"); dash = true }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return String(out.prefix(60))
    }

    // MARK: Bottles

    @discardableResult
    func save(_ b: BottleValue) -> String {
        var v = b.sanitized()
        v.updatedAt = Date()
        if v.createdAt == nil { v.createdAt = Date() }
        let o = object(BarBottle.self, uuid: v.id) ?? insert(BarBottle.self)
        BarStore.apply(v, to: o)
        if v.isDefault { clearOtherDefaults(of: v) }
        commit()
        placeBatches()
        return v.id
    }

    func updateBottle(_ id: String, _ change: (inout BottleValue) -> Void) {
        guard let o = object(BarBottle.self, uuid: id) else { return }
        var v = BarStore.value(o)
        change(&v)
        v = v.sanitized()
        v.updatedAt = Date()
        BarStore.apply(v, to: o)
        if v.isDefault { clearOtherDefaults(of: v) }
        commit()
        placeBatches()
    }

    /// Several new bottles in one save.
    func add(_ bottles: [BottleValue]) {
        batch { for b in bottles { save(b) } }
        placeBatches()
    }

    /// Your own order for a company's bottles: each whiskey's `sort`.
    func setOrder(_ ids: [String]) {
        batch {
            for (i, id) in ids.enumerated() {
                guard var e = data.expressionByID[id], e.sort != i else { continue }
                e.sort = i
                save(e)
            }
        }
    }

    /// A bottle on a line's base whose batch (or a pick that is a batch code: "26C")
    /// the catalog knows goes on that batch's expression, its pours with it
    /// (Logic/Batches.swift). Runs at launch and after every bottle save, so a batch
    /// entered by hand finds its place once the catalog adds it.
    func placeBatches() {
        guard batching == 0 else { return }
        var changed = false
        for o in fetch(BarBottle.self) {
            // Bottles bought before their base had a line, when the base was
            // itself one batch (Stagg was 25B), were that batch.
            guard let e = o.expressionID, let former = Batches.formerBatch[e], (o.batch ?? "").isEmpty,
                  (o.createdAt ?? .distantPast) < former.until else { continue }
            o.batch = former.batch
            changed = true
        }
        if changed { commit() }
        let moves = Batches.placements(data.expressions, data.bottles)
        guard !moves.isEmpty else { return }
        let pours = fetch(BarPour.self)
        for m in moves {
            guard let o = object(BarBottle.self, uuid: m.bottle) else { continue }
            o.expressionID = m.to
            o.batch = ""
            if m.byPick { o.pick = "" }
            o.isDefault = false
            o.updatedAt = Date()
            for p in pours where p.bottleID == m.bottle { p.expressionID = m.to }
        }
        commit()
    }

    private func clearOtherDefaults(of v: BottleValue) {
        for o in fetch(BarBottle.self) where o.isDefault && o.expressionID == v.expressionID && o.uuid?.uuidString != v.id {
            o.isDefault = false
        }
    }

    /// Undoes opening, finishing or parting with a bottle: it goes back exactly as `b` has it.
    func putBack(_ b: BottleValue) {
        updateBottle(b.id) {
            $0.status = b.status
            $0.fill = b.fill
            $0.openedAt = b.openedAt
            $0.killedAt = b.killedAt
            $0.exit = b.exit
            $0.isDefault = b.isDefault
        }
    }

    func deleteBottle(_ id: String) {
        guard let o = object(BarBottle.self, uuid: id) else { return }
        context.delete(o)
        commit()
    }

    /// Puts back a bottle that was just deleted.
    func restoreBottle(_ b: BottleValue, photo: Data?) {
        batch {
            save(b)
            if let photo { object(BarBottle.self, uuid: b.id)?.photo = photo }
        }
    }

    func setPhoto(_ jpeg: Data?, bottle id: String) {
        guard let o = object(BarBottle.self, uuid: id) else { return }
        o.photo = jpeg
        o.updatedAt = Date()
        commit()
    }

    func photo(bottle id: String) -> Data? { object(BarBottle.self, uuid: id)?.photo }

    // MARK: Pours

    @discardableResult
    func save(_ p: PourValue) -> String {
        let v = p.sanitized()
        let o = object(BarPour.self, uuid: v.id) ?? insert(BarPour.self)
        BarStore.apply(v, to: o)
        commit()
        return v.id
    }

    /// Logs a pour the way the web app does: it comes out of the bottle (a
    /// sealed bottle is opened), unless it was had somewhere else.
    @discardableResult
    func logPour(_ p: PourValue) -> String {
        var v = p.sanitized()
        if let bid = v.bottleID, !v.away, let o = object(BarBottle.self, uuid: bid) {
            var b = BarStore.value(o)
            if b.status != .empty {
                b.fill = max(0, BarStore.levelOf(b) - PourMath.ozToFill(v.oz, ml: b.sizeML))
                if b.status == .sealed { b.status = .open }
                b.openedAt = b.openedAt ?? v.pouredAt
                b.updatedAt = Date()
                BarStore.apply(b.sanitized(), to: o)
            }
            if v.expressionID == nil { v.expressionID = b.expressionID }
        }
        let o = insert(BarPour.self)
        BarStore.apply(v, to: o)
        commit()
        return (o.uuid ?? UUID()).uuidString
    }

    /// Takes back a pour just logged (and the rest of its drink): its bottles
    /// go back exactly as they were in `before`, a sealed one sealed again.
    func undoLog(_ id: String, before: [BottleValue]) {
        batch {
            deletePour(id)
            for b in before {
                updateBottle(b.id) {
                    $0.status = b.status
                    $0.fill = b.fill
                    $0.openedAt = b.openedAt
                    $0.killedAt = b.killedAt
                }
            }
        }
    }

    /// The bottles that logging this pour again would come out of, lead first,
    /// or none when its bottle is gone. A finished bottle's replacement on the
    /// shelf stands in for it.
    func bottlesToLogAgain(_ p: PourValue) -> [(bottle: BottleValue, oz: Double)] {
        guard !p.away, p.mixID == nil else { return [] }
        let out = ([p] + mixParts(of: p.id)).map { q -> (bottle: BottleValue, oz: Double)? in
            if let b = q.bottleID.flatMap({ data.bottleByID[$0] }), b.status != .empty { return (b, q.oz) }
            let id = data.expressionID(of: q)
            return id.flatMap { entryByExpression[$0] }.map { ($0.front, q.oz) }
        }
        // A drink is only offered again when everything in it is still here.
        return out.contains { $0 == nil } ? [] : out.compactMap { $0 }
    }

    /// The same again, now: same bottles, size, serve and person; no rating or notes.
    func logAgain(_ p: PourValue) -> (id: String, before: [BottleValue])? {
        let parts = bottlesToLogAgain(p)
        guard let lead = parts.first else { return nil }
        let before = parts.map(\.bottle)
        if p.style == "cocktail", !p.cocktail.isEmpty {
            guard let out = mix(cocktail: p.cocktail, parts: parts.map { ($0.bottle.id, $0.oz) }, rating: nil, notes: "", personID: p.personID) else { return nil }
            return (out.leadID, before)
        }
        let id = logPour(PourValue(bottleID: lead.bottle.id, expressionID: lead.bottle.expressionID, oz: p.oz, style: p.style, personID: p.personID))
        return (id, before)
    }

    /// Puts back a pour that was just deleted, with the rest of its drink.
    func restorePours(_ rows: [PourValue]) {
        batch { for p in rows { logPour(p) } }
    }

    /// Edits a pour; a changed size moves the bottle's level by the difference,
    /// and one that turns out to have been had somewhere else goes back in.
    func updatePour(_ p: PourValue) {
        guard let o = object(BarPour.self, uuid: p.id) else { return }
        let prev = BarStore.value(o)
        let v = p.sanitized()
        let took = prev.away ? 0 : prev.oz, takes = v.away ? 0 : v.oz
        if took != takes, let bid = prev.bottleID, let bo = object(BarBottle.self, uuid: bid),
           bo.status == BottleState.open.rawValue {
            bo.fill = Sanitize.unit(bo.fill - PourMath.ozToFill(takes - took, ml: Int(bo.sizeML)))
            bo.updatedAt = Date()
        }
        BarStore.apply(v, to: o)
        if let mix = v.mixID == nil ? v.id : nil {
            for c in fetch(BarPour.self) where c.mixID == mix {
                c.pouredAt = v.pouredAt
                c.personID = v.personID ?? ""
            }
        }
        commit()
    }

    /// Deleting a pour puts the whiskey back if its bottle is still open; a
    /// cocktail's base pour takes the rest of the drink with it.
    func deletePour(_ id: String) {
        guard let o = object(BarPour.self, uuid: id) else { return }
        var rows = [o]
        rows += fetch(BarPour.self).filter { $0.mixID == id }
        for r in rows {
            if !r.away, let bid = r.bottleID, !bid.isEmpty, let bo = object(BarBottle.self, uuid: bid),
               bo.status == BottleState.open.rawValue {
                bo.fill = Sanitize.unit(bo.fill + PourMath.ozToFill(r.oz, ml: Int(bo.sizeML)))
                bo.updatedAt = Date()
            }
            context.delete(r)
        }
        commit()
    }

    /// Tops a bottle up from another (a 375 kept full from a big bottle, or an
    /// infinity bottle fed from anything). The volume moves: the source goes
    /// down by exactly what the target gains. `current` is what the target
    /// really holds now, if its recorded level has drifted. Returns ml moved.
    @discardableResult
    func refill(_ targetID: String, from sourceID: String, to fill: Double = 1, current: Double? = nil) -> Double {
        guard targetID != sourceID,
              let to = object(BarBottle.self, uuid: targetID), let so = object(BarBottle.self, uuid: sourceID) else { return 0 }
        var t = BarStore.value(to), s = BarStore.value(so)
        guard t.status != .empty, s.status != .empty else { return 0 }
        if let current { t.status = .open; t.fill = Sanitize.unit(current) }
        let r = PourMath.refill(target: t, source: s, to: fill)
        guard r.ml > 0 else { return 0 }
        for (o, var v, f) in [(to, t, r.targetFill), (so, s, r.sourceFill)] {
            v.status = .open
            v.fill = f
            v.openedAt = v.openedAt ?? Date()
            v.updatedAt = Date()
            BarStore.apply(v.sanitized(), to: o)
        }
        if s.expressionID != t.expressionID {
            let b = insert(BarBlendPart.self)
            b.uuid = UUID()
            b.bottleID = t.id
            b.expressionID = s.expressionID
            b.ml = r.ml
            b.at = Date()
        }
        commit()
        return r.ml
    }

    nonisolated static func levelOf(_ b: BottleValue) -> Double { b.status == .sealed ? 1 : b.fill }

    var defaultPourOz: Double {
        get { setting("defaultPour").flatMap(Double.init).map { min(4, max(0.25, $0)) } ?? 1.5 }
        set { setSetting("defaultPour", String(min(4, max(0.25, newValue)))) }
    }

    // MARK: People

    @discardableResult
    func save(_ p: PersonValue) -> String {
        let o = object(BarPerson.self, uuid: p.id) ?? insert(BarPerson.self)
        o.uuid = UUID(uuidString: p.id) ?? UUID()
        o.legacyID = Int64(p.legacyID ?? 0)
        o.name = Sanitize.line(p.name, max: Limits.name)
        o.hidden = p.hidden
        commit()
        return o.uuid?.uuidString ?? p.id
    }

    // MARK: Wishlist

    func save(_ w: WishValue) {
        let v = w.sanitized()
        let o = object(BarWish.self, uuid: v.id) ?? insert(BarWish.self)
        BarStore.apply(v, to: o)
        commit()
    }

    func deleteWish(_ id: String) {
        guard let o = object(BarWish.self, uuid: id) else { return }
        context.delete(o)
        commit()
    }

    /// "Found it!": the wish becomes a sealed bottle on the shelf. A wish with
    /// no catalog expression gets a new one from its name and brand.
    @discardableResult
    func found(_ wishID: String, price: Double?, store: String, batch: Batches.Pick? = nil) -> String? {
        guard let w = data.wishes.first(where: { $0.id == wishID }) else { return nil }
        var exprID = w.expressionID ?? ""
        if data.expressionByID[exprID] == nil {
            let brandID = brandID(named: w.brandName)
            exprID = newExpressionID(brand: w.brandName, name: w.name)
            save(ExpressionInfo(id: exprID, brand: brandID, name: w.name.isEmpty ? "New bottle" : w.name))
        }
        var b = BottleValue(expressionID: exprID)
        b.purchasedAt = Date()
        b.price = price
        b.store = store
        // a whiskey released in batches: the batch you found
        Batches.apply(batch, to: &b, all: data.expressions)
        let id = save(b)
        updateWish(wishID) { $0.foundAt = Date() }
        return id
    }

    func updateWish(_ id: String, _ change: (inout WishValue) -> Void) {
        guard let o = object(BarWish.self, uuid: id) else { return }
        var v = BarStore.value(o)
        change(&v)
        BarStore.apply(v.sanitized(), to: o)
        commit()
    }

    /// The brand with this name, or a new one under "Other".
    func brandID(named name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let b = data.brands.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { return b.id }
        let id = BarStore.slug(n.isEmpty ? "other" : n)
        if data.brandByID[id] == nil {
            if data.companyByID["other"] == nil { save(CompanyInfo(id: "other", name: "Other", sort: 999)) }
            save(BrandInfo(id: id.isEmpty ? "other" : id, company: "other", name: n.isEmpty ? "Other" : n))
        }
        return id.isEmpty ? "other" : id
    }

    // MARK: Flights

    @discardableResult
    func save(_ f: FlightValue) -> String {
        var v = f.sanitized()
        if v.createdAt == nil { v.createdAt = Date() }
        let o = object(BarFlight.self, uuid: v.id) ?? insert(BarFlight.self)
        o.uuid = UUID(uuidString: v.id) ?? UUID()
        v.id = o.uuid!.uuidString
        o.legacyID = Int64(v.legacyID ?? 0)
        o.json = (try? BarJSON.encoder.encode(v)).map { String(decoding: $0, as: UTF8.self) }
        o.createdAt = v.createdAt
        commit()
        return v.id
    }

    func deleteFlight(_ id: String) {
        guard let o = object(BarFlight.self, uuid: id) else { return }
        context.delete(o)
        commit()
    }

    // MARK: Infinity bottles

    func addToBlend(bottle: String, from expressionID: String, ml: Double) {
        let o = insert(BarBlendPart.self)
        o.uuid = UUID()
        o.bottleID = bottle
        o.expressionID = expressionID
        o.ml = max(0, min(5_000, ml))
        o.at = Date()
        commit()
    }

    // MARK: Settings

    func setting(_ key: String) -> String? { settings[key] }

    func setSetting(_ key: String, _ value: String) {
        let r = NSFetchRequest<BarSetting>(entityName: "BarSetting")
        r.predicate = NSPredicate(format: "key == %@", key)
        let existing = (try? context.fetch(r)) ?? []
        let o = existing.first ?? insert(BarSetting.self)
        for extra in existing.dropFirst() { context.delete(extra) }
        o.key = key
        o.json = String(value.prefix(200_000))
        o.updatedAt = Date()
        commit()
    }

    func setBlantonsLetters(_ v: String) { setSetting("blantonsLetters", Derive.blantonsMask(v)) }

    // MARK: Everything

    func deleteEverything() {
        for name in BarModel.model.entitiesByName.keys {
            let r = NSFetchRequest<NSManagedObject>(entityName: name)
            for o in (try? context.fetch(r)) ?? [] { context.delete(o) }
        }
        commit()
    }

    @ObservationIgnored private var batching = 0

    /// Several writes as one save and one rebuild. Inside, `data` still shows
    /// the bar as it was before the first of them.
    func batch(_ work: () -> Void) {
        batching += 1
        work()
        batching -= 1
        commit()
    }

    func commit() {
        guard batching == 0, context.hasChanges else { return }
        let touched = context.insertedObjects.union(context.updatedObjects).union(context.deletedObjects)
        var kinds = dirty.union(touched.compactMap(\.entity.name))
        do {
            try context.save()
        } catch {
            context.rollback()
            kinds = Self.kinds
            saveError = "That change couldn't be saved, so it was undone. Check that your phone has storage free, then try again."
        }
        reload(kinds)
    }

    // MARK: Mapping

    static func value(_ o: BarBottle) -> BottleValue {
        BottleValue(
            id: (o.uuid ?? UUID()).uuidString, legacyID: o.legacyID > 0 ? Int(o.legacyID) : nil,
            expressionID: o.expressionID ?? "", status: BottleState(rawValue: o.status ?? "") ?? .sealed,
            fill: o.fill, sizeML: Int(o.sizeML), purchasedAt: o.purchasedAt, price: o.price > 0 ? o.price : nil,
            store: o.store ?? "", openedAt: o.openedAt, killedAt: o.killedAt, pick: o.pick ?? "", barrel: o.barrel ?? "",
            notes: o.notes ?? "", isDefault: o.isDefault, exit: o.exitKind ?? "", exitNote: o.exitNote ?? "",
            exitPrice: o.exitPrice > 0 ? o.exitPrice : nil, createdAt: o.createdAt, updatedAt: o.updatedAt,
            hasPhoto: o.photo != nil, batch: o.batch ?? "", proof: o.proof?.doubleValue, age: o.age?.doubleValue
        )
    }

    static func apply(_ v: BottleValue, to o: BarBottle) {
        if o.uuid == nil { o.uuid = UUID(uuidString: v.id) ?? UUID() }
        o.legacyID = Int64(v.legacyID ?? 0)
        o.expressionID = v.expressionID
        o.status = v.status.rawValue
        o.fill = v.fill
        o.sizeML = Int64(v.sizeML)
        o.purchasedAt = v.purchasedAt
        o.price = v.price ?? 0
        o.store = v.store
        o.openedAt = v.openedAt
        o.killedAt = v.killedAt
        o.pick = v.pick
        o.barrel = v.barrel
        o.notes = v.notes
        o.isDefault = v.isDefault
        o.exitKind = v.exit
        o.exitNote = v.exitNote
        o.exitPrice = v.exitPrice ?? 0
        o.createdAt = v.createdAt
        o.updatedAt = v.updatedAt
        o.batch = v.batch
        o.proof = v.proof.map { NSNumber(value: $0) }
        o.age = v.age.map { NSNumber(value: $0) }
    }

    static func value(_ o: BarPour) -> PourValue {
        PourValue(
            id: (o.uuid ?? UUID()).uuidString, legacyID: o.legacyID > 0 ? Int(o.legacyID) : nil,
            bottleID: o.bottleID.nonEmpty, expressionID: o.expressionID.nonEmpty, pouredAt: o.pouredAt ?? .distantPast,
            oz: o.oz, style: o.style ?? "neat", rating: o.rating > 0 ? o.rating : nil, notes: o.notes ?? "",
            tags: BarJSON.strings(o.tags), flightID: o.flightID.nonEmpty, cocktail: o.cocktail ?? "", away: o.away,
            place: o.place ?? "", personID: o.personID.nonEmpty, mixID: o.mixID.nonEmpty
        )
    }

    static func apply(_ v: PourValue, to o: BarPour) {
        if o.uuid == nil { o.uuid = UUID(uuidString: v.id) ?? UUID() }
        o.legacyID = Int64(v.legacyID ?? 0)
        o.bottleID = v.bottleID ?? ""
        o.expressionID = v.expressionID ?? ""
        o.pouredAt = v.pouredAt
        o.oz = v.oz
        o.style = v.style
        o.rating = v.rating ?? 0
        o.notes = v.notes
        o.tags = BarJSON.string(v.tags)
        o.flightID = v.flightID ?? ""
        o.cocktail = v.cocktail
        o.away = v.away
        o.place = v.place
        o.personID = v.personID ?? ""
        o.mixID = v.mixID ?? ""
    }

    static func value(_ o: BarPerson) -> PersonValue {
        PersonValue(id: (o.uuid ?? UUID()).uuidString, legacyID: o.legacyID > 0 ? Int(o.legacyID) : nil,
                    name: o.name ?? "", hidden: o.hidden)
    }

    static func value(_ o: BarWish) -> WishValue {
        WishValue(
            id: (o.uuid ?? UUID()).uuidString, legacyID: o.legacyID > 0 ? Int(o.legacyID) : nil,
            expressionID: o.expressionID.nonEmpty, name: o.name ?? "", brandName: o.brandName ?? "",
            priority: WishPriority(rawValue: o.priority ?? "") ?? .want,
            targetPrice: o.targetPrice > 0 ? o.targetPrice : nil, seenPrice: o.seenPrice > 0 ? o.seenPrice : nil,
            notes: o.notes ?? "",
            sightings: (o.sightings.flatMap { try? BarJSON.decoder.decode([Sighting].self, from: Data($0.utf8)) }) ?? [],
            foundAt: o.foundAt, createdAt: o.createdAt
        )
    }

    static func apply(_ v: WishValue, to o: BarWish) {
        if o.uuid == nil { o.uuid = UUID(uuidString: v.id) ?? UUID() }
        o.legacyID = Int64(v.legacyID ?? 0)
        o.expressionID = v.expressionID ?? ""
        o.name = v.name
        o.brandName = v.brandName
        o.priority = v.priority.rawValue
        o.targetPrice = v.targetPrice ?? 0
        o.seenPrice = v.seenPrice ?? 0
        o.notes = v.notes
        o.sightings = (try? BarJSON.encoder.encode(v.sightings)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        o.foundAt = v.foundAt
        o.createdAt = v.createdAt ?? o.createdAt ?? Date()
    }

    static func value(_ o: BarFlight) -> FlightValue? {
        guard let json = o.json, var f = try? BarJSON.decoder.decode(FlightValue.self, from: Data(json.utf8)) else { return nil }
        f.id = (o.uuid ?? UUID()).uuidString
        return f
    }

    static func value(_ o: BarBlendPart) -> BlendValue {
        BlendValue(bottleID: o.bottleID ?? "", expressionID: o.expressionID ?? "", ml: o.ml, at: o.at)
    }
}

enum BarJSON {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func strings(_ s: String?) -> [String] {
        // Most pours have no tags; skip the parser for them.
        guard let s, s.count > 2, let a = try? decoder.decode([String].self, from: Data(s.utf8)) else { return [] }
        return a
    }

    static func string(_ a: [String]) -> String {
        (try? encoder.encode(a)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let s = self, !s.isEmpty else { return nil }
        return s
    }
}

// MARK: Cocktails

extension BarStore {
    func setPantry(_ ids: Set<String>) {
        let known = ids.filter { Cocktails.ingredientByID[$0] != nil }.sorted()
        setJSONSetting("pantry", Array(known.prefix(200)))
    }

    func togglePantry(_ id: String) {
        var p = pantry
        if p.contains(id) { p.remove(id) } else { p.insert(id) }
        setPantry(p)
    }

    var allCocktails: [Recipe] { Cocktails.book.recipes + customCocktails }

    func recipe(_ id: String) -> Recipe? {
        Cocktails.recipeByID[id] ?? customCocktails.first { $0.id == id }
    }

    /// Saves a recipe of yours; returns its id (a new one gets a `my-` id).
    @discardableResult
    func saveCocktail(_ r: Recipe) -> String? {
        var list = customCocktails
        let others = Set(Cocktails.book.recipes.map(\.id) + list.filter { $0.id != r.id }.map(\.id))
        guard let c = Cocktails.clean(r, taken: others) else { return nil }
        if let i = list.firstIndex(where: { $0.id == r.id }) { list[i] = c } else { list.append(c) }
        setJSONSetting("cocktails", Array(list.prefix(200)))
        return c.id
    }

    func deleteCocktail(_ id: String) {
        batch {
            setJSONSetting("cocktails", customCocktails.filter { $0.id != id })
            setJSONSetting("cocktailFavorites", favoriteCocktails.subtracting([id]).sorted())
        }
    }

    func toggleFavorite(_ id: String) {
        var f = favoriteCocktails
        if f.contains(id) { f.remove(id) } else { f.insert(id) }
        setJSONSetting("cocktailFavorites", f.sorted())
    }

    /// Makes a drink: every part comes out of its bottle (a sealed one is
    /// opened), as one pour per bottle. The first is the drink you rate; the
    /// rest point at it, so deleting it puts everything back. Returns the lead
    /// pour's id and the bottles that ran dry.
    @discardableResult
    func mix(cocktail: String, parts: [(bottleID: String, oz: Double)], rating: Double?, notes: String,
             personID: String?, at date: Date = Date()) -> (leadID: String, dry: [String])? {
        let parts = parts.filter { $0.oz > 0 }.prefix(12)
        guard !parts.isEmpty, !cocktail.isEmpty else { return nil }
        var lead: String?
        var levels: [String: Double] = [:]
        for part in parts {
            guard let bo = object(BarBottle.self, uuid: part.bottleID) else { continue }
            var b = BarStore.value(bo)
            guard b.status != .empty else { continue }
            b.fill = max(0, BarStore.levelOf(b) - PourMath.ozToFill(part.oz, ml: b.sizeML))
            b.status = .open
            b.openedAt = b.openedAt ?? date
            b.updatedAt = Date()
            BarStore.apply(b.sanitized(), to: bo)
            levels[b.id] = b.fill
            var p = PourValue()
            p.bottleID = b.id
            p.expressionID = b.expressionID
            p.pouredAt = date
            p.oz = min(16, part.oz)
            p.style = "cocktail"
            p.cocktail = cocktail
            p.personID = personID
            if lead == nil {
                p.rating = rating
                p.notes = notes
            } else {
                p.mixID = lead
            }
            let v = p.sanitized()
            BarStore.apply(v, to: insert(BarPour.self))
            if lead == nil { lead = v.id }
        }
        guard let lead else { return nil }
        commit()
        return (lead, levels.filter { $0.value <= 0.01 }.map(\.key).sorted())
    }

    /// The other pours in a drink, for its log row.
    func mixParts(of leadID: String) -> [PourValue] {
        mixPartsByLead[leadID] ?? []
    }

    private func jsonSetting<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
        guard let s = setting(key) else { return nil }
        return try? BarJSON.decoder.decode(T.self, from: Data(s.utf8))
    }

    private func setJSONSetting<T: Encodable>(_ key: String, _ value: T) {
        guard let d = try? BarJSON.encoder.encode(value) else { return }
        setSetting(key, String(decoding: d, as: UTF8.self))
    }
}
