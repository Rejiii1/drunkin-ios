import CoreData
import XCTest
@testable import Drunkin

final class ShelfTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func bottle(_ name: String, _ status: BottleStatus = .sealed, fill: Double = 1, distillery: String = "Sample Distillery",
                        type: SpiritType = .bourbon, proof: Double? = 90, rating: Int? = nil, daysAgo: Double = 10) -> BottleFacts {
        var b = BottleFacts(name: name, distillery: distillery, type: type, proof: proof, fill: fill, status: status, rating: rating)
        b.createdAt = now.addingTimeInterval(-daysAgo * 86_400)
        b.updatedAt = b.createdAt
        return b
    }

    // MARK: Rules

    func testFillSnapsAndClamps() {
        XCTAssertEqual(ShelfRules.snapFill(0.42), 0.4)
        XCTAssertEqual(ShelfRules.snapFill(0.43), 0.45)
        XCTAssertEqual(ShelfRules.snapFill(-1), 0)
        XCTAssertEqual(ShelfRules.snapFill(3), 1)
        XCTAssertEqual(ShelfRules.snapFill(.nan), 1)
    }

    func testLoweringFillOpensASealedBottle() {
        let b = ShelfRules.setFill(0.8, on: bottle("A"), now: now)
        XCTAssertEqual(b.status, .open)
        XCTAssertEqual(b.openedAt, now)
        XCTAssertEqual(b.fill, 0.8)
    }

    func testFinishingEmptiesAndReopeningRefills() {
        var b = ShelfRules.setStatus(.finished, on: bottle("A", .open, fill: 0.3), now: now)
        XCTAssertEqual(b.fill, 0)
        XCTAssertEqual(b.finishedAt, now)
        b = ShelfRules.setStatus(.open, on: b, now: now)
        XCTAssertEqual(b.status, .open)
        XCTAssertGreaterThan(b.fill, 0)
        XCTAssertNil(b.finishedAt)
    }

    // MARK: Shelf lines

    func testOpenBottleIsInFrontAndSealedCopiesAreBackups() {
        let sealed1 = bottle("Sample Bourbon", daysAgo: 30)
        let open = bottle("sample  bourbon", .open, fill: 0.5)
        let sealed2 = bottle("Sample Bourbon", daysAgo: 5)
        let other = bottle("Other Rye", type: .rye)
        let lines = Shelf.lines([sealed1, open, sealed2, other])
        XCTAssertEqual(lines.count, 2)
        let line = lines.first { $0.front.name.lowercased().contains("sample") }!
        XCTAssertEqual(line.front.id, open.id)
        XCTAssertEqual(line.backups.map(\.id), [sealed1.id, sealed2.id])
    }

    func testFinishedBottlesAreOffTheShelf() {
        let lines = Shelf.lines([bottle("A", .finished, fill: 0), bottle("B")])
        XCTAssertEqual(lines.map(\.front.name), ["B"])
    }

    func testSummaryCountsLowBottles() {
        let s = Shelf.summary([bottle("A", .open, fill: 0.1), bottle("B", .open, fill: 0.9), bottle("C"), bottle("D", .finished, fill: 0, type: .gin)])
        XCTAssertEqual(s, ShelfSummary(open: 2, sealed: 1, finished: 1, low: 1, types: 1))
    }

    func testWishlistMatchesShelfByNameAndDistillery() {
        let wish = WishFacts(name: "Sample Bourbon", distillery: "Sample Distillery")
        let miss = WishFacts(name: "Sample Bourbon", distillery: "Elsewhere")
        XCTAssertEqual(Shelf.found([wish, miss], in: [bottle("Sample Bourbon")]), [wish.id])
    }

    // MARK: Picker

    func testCrackNewOnlySuggestsSealedBottles() {
        let shelf = [bottle("A", .open, fill: 0.5), bottle("B"), bottle("C", .finished, fill: 0)]
        let picks = BottlePicker.pick(from: shelf, options: PickOptions(mood: .crackNew), now: now, seed: 1)
        XCTAssertEqual(picks.map(\.bottle.name), ["B"])
    }

    func testFavoritePrefersHighestRated() {
        let shelf = [bottle("Low", rating: 2), bottle("High", .open, fill: 0.5, rating: 5), bottle("None")]
        let picks = BottlePicker.pick(from: shelf, options: PickOptions(mood: .favorite), now: now, seed: 7)
        XCTAssertEqual(picks.first?.bottle.name, "High")
    }

    func testForgottenPrefersLongestUntouched() {
        let shelf = [bottle("Recent", .open, fill: 0.5, daysAgo: 1), bottle("Dusty", .open, fill: 0.5, daysAgo: 200)]
        let picks = BottlePicker.pick(from: shelf, options: PickOptions(mood: .forgotten), now: now, seed: 3)
        XCTAssertEqual(picks.first?.bottle.name, "Dusty")
    }

    func testFiltersByTypeAndProof() {
        let shelf = [bottle("Easy", proof: 86), bottle("Bold", proof: 120), bottle("Gin", type: .gin, proof: 94)]
        let opts = PickOptions(mood: .surprise, type: .bourbon, proof: .bold)
        XCTAssertEqual(BottlePicker.pick(from: shelf, options: opts, now: now, seed: 9).map(\.bottle.name), ["Bold"])
    }

    func testSurpriseIsRepeatableForASeed() {
        let shelf = (0..<10).map { bottle("B\($0)") }
        let a = BottlePicker.pick(from: shelf, options: PickOptions(), now: now, seed: 42)
        let b = BottlePicker.pick(from: shelf, options: PickOptions(), now: now, seed: 42)
        XCTAssertEqual(a.map(\.bottle.id), b.map(\.bottle.id))
        XCTAssertEqual(a.count, 3)
    }

    func testEmptyShelfPicksNothing() {
        XCTAssertTrue(BottlePicker.pick(from: [], options: PickOptions(), now: now, seed: 1).isEmpty)
    }

    // MARK: File

    func testShelfFileRoundTrips() throws {
        let file = ShelfFile(bottles: [bottle("A", .open, fill: 0.55, rating: 4)], wishlist: [WishFacts(name: "W", priority: .unicorn)])
        let back = try ShelfFile.decode(ShelfFile.encode(file))
        XCTAssertEqual(back.bottles.first?.name, "A")
        XCTAssertEqual(back.bottles.first?.fill, 0.55)
        XCTAssertEqual(back.bottles.first?.rating, 4)
        XCTAssertEqual(back.wishlist.first?.priority, .unicorn)
    }

    func testImportSanitizesHostileValues() throws {
        var b = bottle(String(repeating: "x", count: 500) + "\u{202E}", .sealed, fill: 0.2, proof: 9_999, rating: 9)
        b.liquidHex = "red; drop"
        b.price = -.infinity
        b.ageYears = 1_000
        let dup = b
        let data = try ShelfFile.encode(ShelfFile(bottles: [b, dup]))
        let f = try ShelfFile.decode(data)
        XCTAssertEqual(f.bottles.count, 1)
        let s = f.bottles[0]
        XCTAssertLessThanOrEqual(s.name.count, Limits.title)
        XCTAssertFalse(s.name.unicodeScalars.contains { $0.value == 0x202E })
        XCTAssertNil(s.proof)
        XCTAssertNil(s.rating)
        XCTAssertNil(s.price)
        XCTAssertNil(s.ageYears)
        XCTAssertEqual(s.liquidHex, "")
        XCTAssertEqual(s.fill, 1)
    }

    func testRejectsOtherFilesAndNewerVersions() throws {
        XCTAssertThrowsError(try ShelfFile.decode(Data("{\"format\":\"something\"}".utf8)))
        var f = ShelfFile()
        f.version = ShelfFile.currentVersion + 1
        XCTAssertThrowsError(try ShelfFile.decode(ShelfFile.encode(f))) { error in
            guard case ShelfImportError.newerVersion = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: Core Data

    func testModelStaysCloudKitCompatible() {
        for entity in ShelfModel.model.entities {
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, entity.name ?? "")
            for (name, attr) in entity.attributesByName {
                XCTAssertTrue(attr.isOptional, "\(entity.name ?? "").\(name) must be optional for CloudKit")
            }
            for (name, rel) in entity.relationshipsByName {
                XCTAssertTrue(rel.isOptional, "\(entity.name ?? "").\(name)")
                XCTAssertNotNil(rel.inverseRelationship, "\(entity.name ?? "").\(name) needs an inverse")
            }
        }
    }

    /// Mirrors schema/cloudkit.ckdb. If this fails, update that file too: CloudKit
    /// Production fields can never be removed or change type once deployed.
    func testModelMatchesCloudKitSchemaFile() {
        let ck: [NSAttributeType: String] = [
            .stringAttributeType: "STRING", .UUIDAttributeType: "STRING", .doubleAttributeType: "DOUBLE",
            .integer64AttributeType: "INT64", .dateAttributeType: "TIMESTAMP",
        ]
        let expected: [String: [String: String]] = [
            "ShelfBottle": [
                "ageYears": "DOUBLE", "createdAt": "TIMESTAMP", "distillery": "STRING", "fill": "DOUBLE",
                "finishedAt": "TIMESTAMP", "liquidHex": "STRING", "name": "STRING", "notes": "STRING",
                "openedAt": "TIMESTAMP", "price": "DOUBLE", "proof": "DOUBLE", "rating": "INT64", "sizeML": "INT64",
                "statusRaw": "STRING", "store": "STRING", "typeRaw": "STRING", "updatedAt": "TIMESTAMP", "uuid": "STRING",
            ],
            "WishItem": [
                "createdAt": "TIMESTAMP", "distillery": "STRING", "name": "STRING", "notes": "STRING",
                "priorityRaw": "STRING", "typeRaw": "STRING", "uuid": "STRING",
            ],
        ]
        var actual: [String: [String: String]] = [:]
        for e in ShelfModel.model.entities {
            actual[e.name ?? ""] = e.attributesByName.mapValues { ck[$0.attributeType] ?? "UNMAPPED" }
        }
        XCTAssertEqual(actual, expected)
    }

    @MainActor
    func testStoreSavesUpdatesImportsAndFindsWishes() throws {
        let store = ShelfStore(persistence: ShelfPersistence(inMemory: true))
        let id = store.save(bottle("Sample Bourbon"))
        store.update(id) { ShelfRules.setFill(0.6, on: $0) }
        XCTAssertEqual(store.bottle(id)?.facts.status, .open)
        XCTAssertEqual(store.bottle(id)?.facts.fill, 0.6)

        store.addBackup(of: id)
        XCTAssertEqual(Shelf.lines(store.allBottles().map(\.facts)).first?.backups.count, 1)

        store.save(WishFacts(name: "Hunted", distillery: "Sample Distillery"))
        let wish = try XCTUnwrap(store.allWishes().first)
        store.found(wish)
        XCTAssertTrue(store.allWishes().isEmpty)
        XCTAssertEqual(store.allBottles().count, 3)

        let data = try store.exportData()
        let other = ShelfStore(persistence: ShelfPersistence(inMemory: true))
        XCTAssertEqual(try other.importData(data), 3)
        XCTAssertEqual(try other.importData(data), 3)
        XCTAssertEqual(other.allBottles().count, 3, "re-importing the same file must not duplicate")
    }
}
