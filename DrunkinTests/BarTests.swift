import CoreData
import XCTest
@testable import Drunkin

@MainActor
final class BarTests: XCTestCase {
    private func store() -> BarStore { BarStore(persistence: BarPersistence(inMemory: true)) }

    // MARK: Catalog

    func testBundledCatalogLoadsAndIsConsistent() {
        let c = Catalog.bundled
        XCTAssertGreaterThan(c.expressions.count, 100)
        let brands = Set(c.brands.map(\.id))
        let companies = Set(c.companies.map(\.id))
        for b in c.brands { XCTAssertTrue(companies.contains(b.company), b.id) }
        for e in c.expressions { XCTAssertTrue(brands.contains(e.brand), e.id) }
        XCTAssertEqual(Set(c.expressions.map(\.id)).count, c.expressions.count, "expression ids are unique")
    }

    func testLiquidColorMatchesWebFormula() {
        XCTAssertEqual(Flavor.liquidHex(ExpressionInfo(id: "x", brand: "b", name: "n", liquid: "#123456")), "#123456")
        // age 6, proof 100: t = 0.275
        XCTAssertEqual(Flavor.liquidHex(ExpressionInfo(id: "x", brand: "b", name: "n", proof: 100, age: 6)), "#d98d38")
    }

    // MARK: Shelf

    func testFrontBottleBackupsAndDeadSoldiers() {
        let s = store()
        let e = Catalog.bundled.expressions[0].id
        var sealed = BottleValue(expressionID: e); sealed.createdAt = Date(timeIntervalSince1970: 1_000)
        var open1 = BottleValue(expressionID: e, status: .open, fill: 0.7)
        var open2 = BottleValue(expressionID: e, status: .open, fill: 0.3)
        open1.openedAt = Date(); open2.openedAt = Date()
        var dead = BottleValue(expressionID: e, status: .empty, fill: 0); dead.killedAt = Date()
        var gifted = BottleValue(expressionID: e, status: .empty, fill: 0, exit: "gifted")
        gifted.killedAt = Date()
        for b in [sealed, open1, open2, dead, gifted] { s.save(b) }

        let entry = s.shelf.entries.first { $0.expr.id == e }
        XCTAssertEqual(entry?.front.id, open2.id, "emptiest open bottle is in front")
        XCTAssertEqual(entry?.backups.map(\.id), [sealed.id])
        XCTAssertEqual(s.shelf.deadSoldiers.map(\.bottle.id), [dead.id])
        XCTAssertEqual(s.shelf.departed.map(\.bottle.id), [gifted.id])

        s.updateBottle(open1.id) { $0.isDefault = true }
        XCTAssertEqual(s.shelf.entries.first { $0.expr.id == e }?.front.id, open1.id, "the pour-from bottle leads")
    }

    func testRatingsAverageToHalfPointsAndSkipOtherPeoplesPours() {
        let s = store()
        let e = Catalog.bundled.expressions[0].id
        let b = s.save(BottleValue(expressionID: e, status: .open, fill: 0.5))
        let friend = s.save(PersonValue(name: "Sample Friend"))
        s.save(PourValue(bottleID: b, expressionID: e, rating: 8))
        s.save(PourValue(bottleID: b, expressionID: e, rating: 7))
        s.save(PourValue(bottleID: b, expressionID: e, rating: 2, personID: friend))
        let stats = s.shelf.entries.first { $0.expr.id == e }?.stats
        XCTAssertEqual(stats?.count, 2)
        XCTAssertEqual(stats?.rating, 7.5)
    }

    func testSearchMatchesNotesAndBrand() {
        let e = ExpressionInfo(id: "x", brand: "b", name: "Sample Reserve", nose: "Cherry cola")
        let entry = ShelfEntry(expr: e, brand: BrandInfo(id: "b", company: "c", name: "Sample Brand"), company: nil,
                               front: BottleValue(expressionID: "x"), open: [], backups: [], bottles: [], stats: nil)
        XCTAssertTrue(Derive.matches(entry, "cherry"))
        XCTAssertTrue(Derive.matches(entry, "sample brand"))
        XCTAssertFalse(Derive.matches(entry, "smoke"))
    }

    func testBlantonsMask() {
        XCTAssertEqual(Derive.blantonsMask("ON"), "...N.O..")
        XCTAssertEqual(Derive.blantonsMask("B.A....S"), "B.A....S")
        XCTAssertEqual(Derive.blantonsMask("blantos"), "BLANTO.S")
        XCTAssertEqual(Derive.blantonsMask("blantons"), "BLANTONS")
    }

    // MARK: Picker

    private func item(_ id: String, type: String = "bourbon", proof: Double? = 100, flavor: [Double] = [2, 2, 2, 2, 2, 2, 2, 2],
                      tags: [String] = [], brand: String = "B", age: Double? = nil, rating: Double? = nil) -> PickItem {
        PickItem(id: id, exprID: id, name: id, brand: brand, type: type, proof: proof, age: age, tags: tags, flavor: flavor,
                 rating: rating, lastPoured: nil, sealed: false)
    }

    func testMoodRankingPrefersMatchingFlavor() {
        let sweet = item("sweet", flavor: [5, 1, 1, 1, 1, 4, 1, 2])
        let spicy = item("spicy", flavor: [1, 1, 5, 2, 1, 1, 1, 2])
        XCTAssertEqual(BarPicker.rank([spicy, sweet], moods: ["sweet"]).first?.item.id, "sweet")
        XCTAssertEqual(BarPicker.rank([spicy, sweet], moods: ["spicy"]).first?.item.id, "spicy")
    }

    func testEasySipperPenalizesHighProof() {
        let hot = item("hot", proof: 125, flavor: [3, 2, 2, 2, 2, 2, 2, 2])
        let easy = item("easy", proof: 86, flavor: [3, 2, 2, 2, 2, 2, 2, 2])
        XCTAssertEqual(BarPicker.rank([hot, easy], moods: ["easy"]).first?.item.id, "easy")
    }

    func testRandomIsRepeatableAndRespectsFilters() {
        let items = (0..<12).map { item("b\($0)", type: $0 % 2 == 0 ? "rye" : "bourbon") }
        var o = BarPicker.Options()
        o.types = ["rye"]
        let a = BarPicker.random(items, options: o, seed: 42)
        XCTAssertEqual(a?.id, BarPicker.random(items, options: o, seed: 42)?.id)
        XCTAssertEqual(a?.type, "rye")
        XCTAssertNil(BarPicker.random([], options: o, seed: 1))
    }

    func testFlightIsThemedSizedAndPouredLowToHigh() {
        let items = (0..<8).map { item("r\($0)", type: "rye", proof: Double(90 + $0 * 5)) } + [item("bourbon")]
        let f = BarPicker.buildFlight(items, theme: "rye", count: 4, seed: 7)
        XCTAssertEqual(f.count, 4)
        XCTAssertTrue(f.allSatisfy { $0.type == "rye" })
        XCTAssertEqual(f.map { $0.proof ?? 0 }, f.map { $0.proof ?? 0 }.sorted())
        XCTAssertEqual(BarPicker.letter(0), "A")
    }

    // MARK: Writes

    func testFoundItCreatesBottleAndCustomExpression() {
        let s = store()
        s.save(WishValue(name: "Mystery Batch", brandName: "Sample Distilling"))
        let wish = s.data.wishes[0]
        let bottleID = s.found(wish.id, price: 59.99, store: "Sample Shop")
        let b = bottleID.flatMap { s.data.bottleByID[$0] }
        XCTAssertNotNil(b)
        XCTAssertEqual(b?.price, 59.99)
        XCTAssertEqual(s.data.expression(b?.expressionID)?.name, "Mystery Batch")
        XCTAssertEqual(s.data.brand(of: s.data.expression(b?.expressionID))?.name, "Sample Distilling")
        XCTAssertNotNil(s.data.wishes[0].foundAt)
    }

    func testEditedExpressionWinsOverCatalog() {
        let s = store()
        var e = Catalog.bundled.expressions[0]
        e.myTake = "Better than I remembered"
        e.flavor = [5, 5, 5, 5, 5, 5, 5, 5]
        s.save(e)
        XCTAssertEqual(s.data.expressionByID[e.id]?.myTake, "Better than I remembered")
        XCTAssertEqual(s.data.expressions.count, Catalog.bundled.expressions.count)
    }

    func testSanitizingClampsHostileValues() {
        var b = BottleValue(expressionID: "Weird ID!!", status: .open, fill: 7)
        b.price = -3
        b.store = String(repeating: "x", count: 500) + "\u{202E}"
        let s = b.sanitized()
        XCTAssertEqual(s.expressionID, "weirdid")
        XCTAssertEqual(s.fill, 1)
        XCTAssertNil(s.price)
        XCTAssertLessThanOrEqual(s.store.count, Limits.title)
        XCTAssertNil(PourValue(rating: 11).sanitized().rating)
        XCTAssertEqual(PourValue(rating: 7.3).sanitized().rating, 7.5)
    }

    // MARK: Import

    private let webExport = """
    {"app":"drunkin","format":2,
     "companies":[{"id":"sample-co","name":"Sample Co","sort":5}],
     "brands":[{"id":"sample-brand","companyId":"sample-co","name":"Sample Brand","label":{"style":"classic","bg":"#EEDDCC","ink":"#112233"},"cap":"#000000","wax":false}],
     "expressions":[{"id":"sample-brand-reserve","brandId":"sample-brand","name":"Reserve","type":"bourbon","proof":101.5,"age":8,
        "tags":["bib"],"flavor":[4,2,3,2,1,3,1,3],"needsCheck":[],"label":null,"myTake":"Solid"}],
     "bottles":[{"id":1,"expressionId":"sample-brand-reserve","status":"open","fill":0.42,"sizeMl":750,"purchasedAt":"2026-01-05",
        "price":45,"store":"Sample Shop","openedAt":"2026-02-01","killedAt":null,"pick":"","barrel":"","notes":"","isDefault":false,
        "exit":"","exitNote":"","exitPrice":null,"createdAt":"2026-01-05 18:00:00"},
       {"id":2,"expressionId":"sample-brand-reserve","status":"sealed","fill":1,"sizeMl":750,"createdAt":"2026-01-06 18:00:00"}],
     "pours":[{"id":10,"bottleId":1,"expressionId":"sample-brand-reserve","pouredAt":"2026-02-01T21:30:00.000Z","oz":1.5,
        "style":"neat","rating":8.5,"notes":"Cherry","tags":[],"flightId":3,"cocktail":"","away":false,"place":"","personId":null,"mixId":null},
       {"id":11,"bottleId":1,"pouredAt":"2026-02-02 21:30:00","oz":1,"style":"rocks","rating":null,"notes":"","personId":4}],
     "people":[{"id":4,"name":"Sample Friend","hidden":false}],
     "wishlist":[{"id":5,"expressionId":null,"name":"Unicorn Batch","brandName":"Sample Brand","priority":"unicorn",
        "targetPrice":120,"seenPrice":null,"notes":"","foundAt":null,"createdAt":"2026-01-01 00:00:00",
        "sightings":[{"id":1,"at":"2026-03-01","store":"Sample Shop","price":150,"note":""}]}],
     "flights":[{"id":3,"name":"Rye night","theme":"rye","blind":true,"revealed":false,"items":[1,2],
        "notes":{"1":{"rating":8,"notes":"spicy"}},"tasting":false,"createdAt":"2026-02-01 20:00:00"}],
     "collections":[],
     "blends":[],
     "settings":{"blantonsLetters":"BL"}}
    """

    func testImportsWebExportAndReimportDoesNotDuplicate() throws {
        let s = store()
        let sum = try s.importAny(Data(webExport.utf8))
        XCTAssertEqual(sum.bottles, 2)
        XCTAssertEqual(sum.pours, 2)
        XCTAssertEqual(s.data.bottles.count, 2)
        XCTAssertEqual(s.data.expressionByID["sample-brand-reserve"]?.myTake, "Solid")
        XCTAssertEqual(s.data.brandByID["sample-brand"]?.colors?.bg, "#eeddcc")
        let entry = s.shelf.entries.first { $0.expr.id == "sample-brand-reserve" }
        XCTAssertEqual(entry?.front.fill, 0.42)
        XCTAssertEqual(entry?.backups.count, 1)
        XCTAssertEqual(entry?.stats?.count, 1, "the friend's pour isn't yours")
        XCTAssertEqual(entry?.stats?.rating, 8.5)
        let flight = try XCTUnwrap(s.data.flights.first)
        XCTAssertEqual(flight.items.count, 2)
        XCTAssertEqual(flight.notes[flight.items[0]]?.notes, "spicy")
        XCTAssertEqual(s.data.pours.first { $0.legacyID == 10 }?.flightID, flight.id)
        XCTAssertEqual(s.data.wishes.first?.sightings.first?.price, 150)
        XCTAssertEqual(s.data.blantonsLetters, "BL......")

        try s.importAny(Data(webExport.utf8))
        XCTAssertEqual(s.data.bottles.count, 2)
        XCTAssertEqual(s.data.pours.count, 2)
        XCTAssertEqual(s.data.wishes.count, 1)
        XCTAssertEqual(s.data.flights.count, 1)
    }

    func testOwnBackupRoundTrips() throws {
        let a = store()
        try a.importAny(Data(webExport.utf8))
        let data = try a.exportData()
        let b = store()
        try b.importAny(data)
        XCTAssertEqual(Set(b.data.bottles.map(\.id)), Set(a.data.bottles.map(\.id)))
        XCTAssertEqual(b.data.pours.count, 2)
        XCTAssertEqual(b.data.expressionByID["sample-brand-reserve"]?.proof, 101.5)
        try b.importAny(data)
        XCTAssertEqual(b.data.bottles.count, 2)
    }

    /// The web app keeps a boolean `glass` and style names in label objects,
    /// and one bad row must not sink the whole file.
    func testImportToleratesOddLabelValuesAndBadRows() throws {
        let json = """
        {"app":"drunkin","format":1,
         "brands":[{"id":"sample-brand","companyId":"sample-co","name":"Sample Brand","label":{"style":"classic","glass":true,"bg":"#112233"},"cap":"#000000","wax":false}],
         "companies":[{"id":"sample-co","name":"Sample Co","sort":1}],
         "expressions":[{"id":"sample-x","brandId":"sample-brand","name":"X","type":"rye","proof":100,"label":{"style":"knob","glass":false,"series":"LIMITED"},"flavor":[1,2,3,4,5,0,1,2]}],
         "bottles":[{"id":1,"expressionId":"sample-x","status":"open","fill":0.5,"sizeMl":750},
                    {"id":2,"expressionId":null,"status":"open"},
                    "garbage",
                    {"id":3,"expressionId":"sample-x","status":"sealed","fill":1,"sizeMl":750}],
         "settings":{"blantonsLetters":"...N.O..","guestShowSealed":false,"pantry":[],"defaultPour":1.5}}
        """
        let s = store()
        let sum = try s.importAny(Data(json.utf8))
        XCTAssertEqual(sum.bottles, 2)
        XCTAssertEqual(sum.skipped, 2)
        XCTAssertEqual(s.data.expressionByID["sample-x"]?.series, "LIMITED")
        XCTAssertEqual(s.data.brandByID["sample-brand"]?.colors?.bg, "#112233")
        XCTAssertEqual(s.shelf.entries.first { $0.expr.id == "sample-x" }?.backups.count, 1)
    }

    func testImportsTheWebAppZip() throws {
        let s = store()
        let zip = Self.storedZip([("drunkin.json", Data(webExport.utf8)), ("photos/0123456789abcdef.jpg", Data([1, 2, 3]))])
        XCTAssertTrue(ZipReader.isZip(zip))
        let sum = try s.importAny(zip)
        XCTAssertEqual(sum.bottles, 2)
        XCTAssertEqual(s.data.pours.count, 2)
    }

    /// A stored (uncompressed) zip, like the web app writes. CRCs are left at 0;
    /// the reader doesn't check them.
    static func storedZip(_ entries: [(String, Data)]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16((v >> 16) & 0xFFFF) }
        var out: [UInt8] = []
        var central: [UInt8] = []
        for (name, data) in entries {
            let n = Array(name.utf8)
            let offset = out.count
            out += le32(0x04034B50) + le16(20) + le16(0x0800) + le16(0) + le16(0) + le16(0) + le32(0)
            out += le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + n + Array(data)
            central += le32(0x02014B50) + le16(20) + le16(20) + le16(0x0800) + le16(0) + le16(0) + le16(0) + le32(0)
            central += le32(data.count) + le32(data.count) + le16(n.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
            central += le32(offset) + n
        }
        let dirStart = out.count
        out += central
        out += le32(0x06054B50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count) + le32(central.count) + le32(dirStart) + le16(0)
        return Data(out)
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try store().importAny(Data("{\"hello\":1}".utf8)))
        XCTAssertThrowsError(try store().importAny(Data("not json".utf8)))
    }

    func testWebDates() {
        XCTAssertNotNil(WebDate.parse("2026-01-05"))
        XCTAssertNotNil(WebDate.parse("2026-01-05 18:00:00"))
        XCTAssertNotNil(WebDate.parse("2026-02-01T21:30:00.000Z"))
        XCTAssertNil(WebDate.parse(""))
    }

    // MARK: Model

    func testModelStaysCloudKitCompatible() {
        for entity in BarModel.model.entities {
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, entity.name ?? "")
            XCTAssertTrue(entity.relationshipsByName.isEmpty, entity.name ?? "")
            for (name, attr) in entity.attributesByName {
                XCTAssertTrue(attr.isOptional, "\(entity.name ?? "").\(name) must be optional for CloudKit")
            }
        }
    }

    /// Mirrors schema/cloudkit.ckdb. If this fails, update that file too:
    /// CloudKit Production fields can never be removed or change type.
    func testModelMatchesCloudKitSchemaFile() {
        let ck: [NSAttributeType: String] = [
            .stringAttributeType: "STRING", .UUIDAttributeType: "STRING", .doubleAttributeType: "DOUBLE",
            .integer64AttributeType: "INT64", .booleanAttributeType: "INT64", .dateAttributeType: "TIMESTAMP",
            .binaryDataAttributeType: "BYTES",
        ]
        let S = "STRING", D = "TIMESTAMP", F = "DOUBLE", I = "INT64", B = "BYTES"
        let expected: [String: [String: String]] = [
            "BarCatalogEdit": ["kind": S, "key": S, "json": S, "removed": I, "updatedAt": D],
            "BarBottle": ["uuid": S, "legacyID": I, "expressionID": S, "status": S, "fill": F, "sizeML": I, "purchasedAt": D,
                          "price": F, "store": S, "openedAt": D, "killedAt": D, "pick": S, "barrel": S, "notes": S,
                          "isDefault": I, "exitKind": S, "exitNote": S, "exitPrice": F, "photo": B, "createdAt": D, "updatedAt": D,
                          "batch": S, "proof": F, "age": F],
            "BarPour": ["uuid": S, "legacyID": I, "bottleID": S, "expressionID": S, "pouredAt": D, "oz": F, "style": S,
                        "rating": F, "notes": S, "tags": S, "flightID": S, "cocktail": S, "away": I, "place": S,
                        "personID": S, "mixID": S],
            "BarPerson": ["uuid": S, "legacyID": I, "name": S, "hidden": I],
            "BarWish": ["uuid": S, "legacyID": I, "expressionID": S, "name": S, "brandName": S, "priority": S,
                        "targetPrice": F, "seenPrice": F, "notes": S, "sightings": S, "foundAt": D, "createdAt": D],
            "BarFlight": ["uuid": S, "legacyID": I, "json": S, "createdAt": D],
            "BarBlendPart": ["uuid": S, "bottleID": S, "expressionID": S, "ml": F, "at": D],
            "BarSetting": ["key": S, "json": S, "updatedAt": D],
        ]
        var actual: [String: [String: String]] = [:]
        for e in BarModel.model.entities {
            actual[e.name ?? ""] = e.attributesByName.mapValues { ck[$0.attributeType] ?? "UNMAPPED" }
        }
        XCTAssertEqual(actual, expected)
    }

    // MARK: Ounces

    func testPourComesOutOfTheBottleAndDeletingPutsItBack() {
        let s = store()
        let e = Catalog.bundled.expressions[0].id
        let b = s.save(BottleValue(expressionID: e))
        let p = s.logPour(PourValue(bottleID: b, expressionID: e, oz: 1.5))
        let after = s.data.bottleByID[b]
        XCTAssertEqual(after?.status, .open)
        XCTAssertEqual(after?.fill ?? 0, 1 - 1.5 / (750 / 29.5735), accuracy: 0.002)
        var edited = s.data.pours.first { $0.id == p }!
        edited.oz = 2
        s.updatePour(edited)
        XCTAssertEqual(s.data.bottleByID[b]?.fill ?? 0, 1 - 2 / (750 / 29.5735), accuracy: 0.002)
        s.deletePour(p)
        XCTAssertEqual(s.data.bottleByID[b]?.fill ?? 0, 1, accuracy: 0.002)
        XCTAssertTrue(s.data.pours.isEmpty)
    }

    func testAwayPourLeavesTheBottleAlone() {
        let s = store()
        let e = Catalog.bundled.expressions[0].id
        let b = s.save(BottleValue(expressionID: e, status: .open, fill: 0.5))
        s.logPour(PourValue(bottleID: b, expressionID: e, oz: 2, away: true))
        XCTAssertEqual(s.data.bottleByID[b]?.fill, 0.5)
    }

    func testRefillMovesVolumeBetweenBottles() {
        let s = store()
        let e = Catalog.bundled.expressions[0].id
        let small = s.save(BottleValue(expressionID: e, status: .open, fill: 0.2, sizeML: 375))
        let big = s.save(BottleValue(expressionID: e, sizeML: 1750))
        let ml = s.refill(small, from: big)
        XCTAssertEqual(ml, 300, accuracy: 0.5)
        XCTAssertEqual(s.data.bottleByID[small]?.fill ?? 0, 1, accuracy: 0.002)
        XCTAssertEqual(s.data.bottleByID[big]?.fill ?? 0, 1 - 300 / 1750, accuracy: 0.002)
        XCTAssertEqual(s.data.bottleByID[big]?.status, .open)
        XCTAssertTrue(s.data.blends.isEmpty, "same whiskey: not a blend")
    }

    func testRefillStopsWhenTheSourceRunsDry() {
        let r = PourMath.refill(target: BottleValue(status: .open, fill: 0, sizeML: 750),
                                source: BottleValue(status: .open, fill: 0.1, sizeML: 750), to: 1)
        XCTAssertEqual(r.ml, 75, accuracy: 0.01)
        XCTAssertEqual(r.sourceFill, 0, accuracy: 0.0001)
    }
}
