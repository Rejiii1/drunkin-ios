import CoreData
import RealityKit
import XCTest
@testable import Drunkin

/// The parts that keep the bar quick and steady: what gets rebuilt when, saves
/// that go together, undo, search, and the 3D room's cache.
@MainActor
final class BarUpkeepTests: XCTestCase {
    private func store() -> BarStore { BarStore(persistence: BarPersistence(inMemory: true)) }
    private var whiskeys: [ExpressionInfo] { Catalog.bundled.expressions.filter { $0.line == nil } }

    // MARK: Store

    func testAddingSeveralBottlesIsOneRebuild() {
        let s = store()
        let before = s.data.revision
        s.add(whiskeys.prefix(5).map { BottleValue(expressionID: $0.id) })
        XCTAssertEqual(s.data.bottles.count, 5)
        XCTAssertLessThanOrEqual(s.data.revision - before, 2)
        XCTAssertEqual(s.shelf.entries.count, 5)
    }

    func testASettingLeavesTheBarAlone() {
        let s = store()
        s.save(BottleValue(expressionID: whiskeys[0].id))
        let before = s.data.revision
        s.defaultPourOz = 2
        s.togglePantry(Cocktails.book.ingredients[0].id)
        XCTAssertEqual(s.data.revision, before)
        XCTAssertEqual(s.defaultPourOz, 2)
        XCTAssertEqual(s.pantry, [Cocktails.book.ingredients[0].id])
    }

    func testSnapshotKeepsUpWithEachKindOfChange() {
        let s = store()
        let e = whiskeys[0].id
        let b = s.save(BottleValue(expressionID: e, status: .open, fill: 0.8))
        XCTAssertEqual(s.entry(e)?.front.id, b)
        XCTAssertEqual(s.bottles(of: e).count, 1)
        s.save(PourValue(bottleID: b, expressionID: e, rating: 9))
        XCTAssertEqual(s.entry(e)?.stats?.rating, 9)
        var mine = whiskeys[0]
        mine.name = "Renamed"
        s.save(mine)
        XCTAssertEqual(s.entry(e)?.expr.name, "Renamed")
        XCTAssertTrue(s.catalogIndex.search("renamed", limit: 5).contains { $0.id == e })
        s.deleteBottle(b)
        XCTAssertNil(s.entry(e))
        XCTAssertTrue(s.bottles(of: e).isEmpty)
    }

    func testCocktailMenuFollowsPantryAndShelf() {
        let s = store()
        XCTAssertTrue(s.cocktailMenu.allSatisfy { !$0.ready })
        let bourbon = whiskeys.first { $0.kind == .bourbon }!
        s.save(BottleValue(expressionID: bourbon.id, status: .open, fill: 1))
        s.setPantry(Set(Cocktails.book.ingredients.map(\.id)))
        XCTAssertTrue(s.cocktailMenu.contains { $0.ready })
    }

    func testOrderIsKept() {
        let s = store()
        let ids = whiskeys.prefix(3).map(\.id)
        s.setOrder(ids.reversed())
        XCTAssertEqual(ids.reversed().map { s.data.expressionByID[$0]?.sort }, [0, 1, 2])
    }

    // MARK: Undo

    func testFinishingAndDeletingABottleCanBeUndone() throws {
        let s = store()
        let id = s.save(BottleValue(expressionID: whiskeys[0].id, status: .open, fill: 0.4, notes: "From a friend"))
        s.setPhoto(Data([1, 2, 3]), bottle: id)
        let was = try XCTUnwrap(s.data.bottleByID[id])
        s.updateBottle(id) { $0.status = .empty; $0.fill = 0; $0.killedAt = Date() }
        XCTAssertNil(s.entry(was.expressionID))
        s.putBack(was)
        XCTAssertEqual(s.data.bottleByID[id]?.fill, 0.4)
        XCTAssertNil(s.data.bottleByID[id]?.killedAt)
        XCTAssertEqual(s.shelf.deadSoldiers.count, 0)

        s.deleteBottle(id)
        XCTAssertNil(s.data.bottleByID[id])
        s.restoreBottle(was, photo: Data([1, 2, 3]))
        XCTAssertEqual(s.data.bottleByID[id]?.notes, "From a friend")
        XCTAssertEqual(s.photo(bottle: id), Data([1, 2, 3]))
        XCTAssertEqual(s.data.bottleByID[id]?.hasPhoto, true)
    }

    func testStatusSetByHandAgreesWithTheRest() {
        var b = BottleValue(expressionID: "x", status: .empty, fill: 0, exit: "gifted")
        b.killedAt = Date()
        b.status = .open
        b.fill = 0.5
        b.settle()
        XCTAssertNil(b.killedAt)
        XCTAssertEqual(b.exit, "")
        XCTAssertNotNil(b.openedAt)
        b.status = .sealed
        b.settle()
        XCTAssertEqual(b.fill, 1)
        XCTAssertNil(b.openedAt)
        b.status = .empty
        b.settle()
        XCTAssertEqual(b.fill, 0)
        XCTAssertNotNil(b.killedAt)
    }

    // MARK: Search

    func testSearchIgnoresApostrophesAccentsAndCase() {
        var d = BarData()
        d.brands = [BrandInfo(id: "sample", company: "co", name: "Sample’s Réserve")]
        d.expressions = [ExpressionInfo(id: "sample-one", brand: "sample", name: "One")]
        d.reindex(catalog: true)
        let index = CatalogIndex(d)
        for q in ["samples reserve", "Sample's", "SAMPLE’S RÉSERVE one"] {
            XCTAssertEqual(index.search(q, limit: 5).map(\.id), ["sample-one"], q)
            XCTAssertEqual(index.toAdd(q).map(\.id), ["sample-one"], q)
        }
        XCTAssertTrue(index.search("two", limit: 5).isEmpty)
        XCTAssertEqual(index.toAdd("").count, 1)
    }

    // MARK: Backup

    func testBackupBringsPhotosPantryRecipesAndFavorites() throws {
        let a = store()
        let id = a.save(BottleValue(expressionID: whiskeys[0].id))
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.orange.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        a.setPhoto(picture, bottle: id)
        a.togglePantry(Cocktails.book.ingredients[0].id)
        var mine = Cocktails.book.recipes[0]
        mine.id = ""
        mine.name = "House Special"
        let recipe = try XCTUnwrap(a.saveCocktail(mine))
        a.toggleFavorite(recipe)
        a.defaultPourOz = 0.75

        let b = store()
        let file = try a.exportData()
        try b.importAny(file)
        try b.importAny(file)
        XCTAssertNotNil(b.photo(bottle: id))
        XCTAssertEqual(b.pantry, a.pantry)
        XCTAssertEqual(b.customCocktails.map(\.name), ["House Special"])
        XCTAssertEqual(b.favoriteCocktails, [recipe])
        XCTAssertEqual(b.defaultPourOz, 0.75)
    }

    // MARK: The 3D room

    private func request(_ s: BarStore, _ arrange: String = "company") -> String? {
        RoomRequest.text(s.data, arrange: arrange, decor: "some", showcases: true)
    }

    func testOnlyTheLayoutChangesTheRoom() {
        let s = store()
        let e = whiskeys[0].id
        let b = s.save(BottleValue(expressionID: e, status: .open, fill: 0.9))
        s.save(BottleValue(expressionID: whiskeys[1].id))
        let first = request(s)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, request(s))
        s.logPour(PourValue(bottleID: b, expressionID: e, rating: 8, notes: "Cherry"))
        s.save(WishValue(expressionID: whiskeys[2].id))
        XCTAssertEqual(first, request(s), "a pour, a note and a wish leave the room standing")
        s.save(BottleValue(expressionID: whiskeys[3].id))
        XCTAssertNotEqual(first, request(s), "a new bottle doesn't")
        XCTAssertNotEqual(request(s, "company"), request(s, "rating"))
    }

    func testStandInLevelsKeepTheOrder() {
        let b = [0.9, 0.2, 0.02, 0.5].enumerated().map { BottleValue(id: "b\($0.offset)", expressionID: "x", status: .open, fill: $0.element) }
        let one = RoomRequest.levels(b, across: false)
        XCTAssertEqual(b.sorted { one[$0.id]! < one[$1.id]! }.map(\.id), ["b2", "b1", "b3", "b0"])
        XCTAssertLessThanOrEqual(one["b2"]!, 0.05)
        XCTAssertGreaterThan(one["b1"]!, 0.05)
        let all = RoomRequest.levels(b, across: true)
        XCTAssertLessThan(all["b1"]!, 0.33)
        XCTAssertTrue((0.33..<0.66).contains(all["b3"]!))
        XCTAssertGreaterThanOrEqual(all["b0"]!, 0.66)
    }

    private func room(ids: (String, String), y: Float = 1) -> Data {
        func b64<T>(_ a: [T]) -> String { a.withUnsafeBytes { Data($0) }.base64EncodedString() }
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { c in
            UIColor.brown.setFill()
            c.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let position = b64([0, 0, 0, 1, 0, 0, 0, y, 0] as [Float]), normal = b64([0, 0, 1, 0, 0, 1, 0, 0, 1] as [Float])
        let uv = b64([0, 0, 1, 0, 0, 1] as [Float]), index = b64([0, 1, 2] as [UInt32])
        return Data("""
        {"geometries":{"\(ids.0)":{"count":3,"position":"\(position)","normal":"\(normal)","uv":"\(uv)","color":null,"colorSize":0,"index":"\(index)"}},
         "textures":{"\(ids.1)":{"url":"data:image/png;base64,\(dot.base64EncodedString())","repeat":[1,1],"offset":[0,0],"wrap":true}},
         "meshes":[{"geometry":"\(ids.0)","matrix":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1],"renderOrder":0,
           "material":{"type":"MeshStandardMaterial","color":"#ffffff","emissive":"#000000","emissiveIntensity":0,"roughness":0.5,"metalness":0,
             "clearcoat":0,"opacity":1,"transparent":false,"additive":false,"doubleSided":false,"backSide":false,"vertexColors":false,"alphaTest":0,
             "map":"\(ids.1)","normalMap":null}}],
         "lights":[],"width":4,
         "consts":{"TIERS":3,"TIER_H":2,"SPACING":1,"GAP":1,"DEPTH":1,"BOTTLE_SCALE":1,"FLOOR":0,"CEIL":6},
         "secs":[{"key":"a","label":"A","start":0,"end":4}],"placed":[]}
        """.utf8)
    }

    func testARoomIsKnownByWhatsInIt() throws {
        let a = try XCTUnwrap(RoomScene.decode(room(ids: ("g1", "t1"))))
        let same = try XCTUnwrap(RoomScene.decode(room(ids: ("g9", "t9"))))
        let taller = try XCTUnwrap(RoomScene.decode(room(ids: ("g1", "t1"), y: 2)))
        XCTAssertEqual(a.look, same.look, "three.js's own names don't count")
        XCTAssertEqual(Set(a.geometries.keys), Set(same.geometries.keys))
        XCTAssertNotEqual(a.look, taller.look)
        XCTAssertNotNil(a.geometries[a.meshes[0].geometry])
        XCTAssertNotNil(a.meshes[0].material.map.flatMap { a.textures[$0] })
        XCTAssertNil(RoomScene.decode(Data("{}".utf8)))
    }

    func testARoomGoesUpAndItsPartsAreUsedAgain() async throws {
        #if targetEnvironment(simulator) && arch(x86_64)
        // CI's Intel Macs have no GPU: RealityKit itself stops the app as it starts there.
        throw XCTSkip("RealityKit needs a GPU")
        #else
        let a = try XCTUnwrap(RoomScene.decode(room(ids: ("g1", "t1"))))
        let ready = await RoomBuilder.prepare(a)
        XCTAssertEqual(ready.geometries[a.meshes[0].geometry]?.count, 1)
        XCTAssertEqual(ready.textures.count, 1)
        XCTAssertEqual(RoomBuilder.build(a, ready).children.count, 1)
        let again = await RoomBuilder.prepare(try XCTUnwrap(RoomScene.decode(room(ids: ("g2", "t2")))))
        XCTAssertTrue(ready.geometries.values.first?.first?.mesh === again.geometries.values.first?.first?.mesh)
        #endif
    }
}
