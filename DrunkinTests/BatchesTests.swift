import XCTest
@testable import Drunkin

/// Whiskeys released in batches (Logic/Batches.swift), as the web app's shared/batches.js.
@MainActor
final class BatchesTests: XCTestCase {
    private func store() -> BarStore { BarStore(persistence: BarPersistence(inMemory: true)) }

    func testBatchCodesCompareLooselyAndSortNewestFirst() {
        XCTAssertEqual(Batches.code("Batch 26 f"), "26F")
        XCTAssertEqual(Batches.code("25-B"), "25B")
        let order = { (xs: [String]) in xs.sorted { Batches.newestFirst($0, $1) } }
        XCTAssertEqual(order(["24A", "26F", "18", "26A", "12"]), ["26F", "26A", "24A", "18", "12"])
        XCTAssertEqual(order(["A126", "C925", "B525", "C924"]), ["A126", "C925", "B525", "C924"])
        XCTAssertEqual(order(["2024", "2026", "2025"]), ["2026", "2025", "2024"])
        XCTAssertEqual(Batches.name("2025"), "2025 release")
        XCTAssertEqual(Batches.name("26C"), "Batch 26C")
    }

    func testABottlesOwnFiguresWin() {
        let e = ExpressionInfo(id: "stagg", brand: "stagg", name: "Stagg", proof: 130, line: "stagg")
        XCTAssertEqual(Batches.withBottle(e, BottleValue(expressionID: "stagg")), e)
        var b = BottleValue(expressionID: "stagg")
        b.batch = "27Z"; b.proof = 120
        let x = Batches.withBottle(e, b)
        XCTAssertEqual(x.batch, "27Z")
        XCTAssertEqual(x.proof, 120)
        XCTAssertNil(x.age)
    }

    func testTheCatalogShipsLinesWithBatches() {
        let all = Catalog.bundled.expressions
        let stagg = Batches.of(all, base: "stagg")
        XCTAssertGreaterThan(stagg.count, 5)
        XCTAssertTrue(Batches.isBase(all.first { $0.id == "stagg" }))
        XCTAssertFalse(Batches.of(all, base: "the-reveries-rare-release-rye").isEmpty)
        for e in all where e.line != nil && e.line != e.id {
            XCTAssertNotNil(all.first { $0.id == e.line }, "\(e.id)'s line \(e.line!) is missing")
            XCTAssertFalse(Batches.isListed(e))
        }
    }

    func testPickerPutsTheBottleOnItsBatchOrTheBase() {
        let all = [
            ExpressionInfo(id: "stagg", brand: "stagg", name: "Stagg", line: "stagg"),
            ExpressionInfo(id: "stagg-26c", brand: "stagg", name: "Stagg 26C", proof: 130.2, batch: "26C", line: "stagg"),
            ExpressionInfo(id: "stagg-26f", brand: "stagg", name: "Stagg 26F", proof: 122.1, batch: "26F", line: "stagg"),
        ]
        // the base starts on the newest batch, or the one the search named
        XCTAssertEqual(Batches.start(all[0], all: all)?.choice, .batch("stagg-26f"))
        XCTAssertEqual(Batches.start(all[0], all: all, search: "stagg 26c")?.choice, .batch("stagg-26c"))
        XCTAssertNil(Batches.start(ExpressionInfo(id: "x", brand: "x", name: "X"), all: all))

        var b = BottleValue(expressionID: "stagg")
        Batches.apply(Batches.Pick(base: "stagg", choice: .batch("stagg-26c")), to: &b, all: all)
        XCTAssertEqual(b.expressionID, "stagg-26c")
        Batches.apply(Batches.Pick(base: "stagg", choice: .other, batch: "batch 26f", proof: "", age: ""), to: &b, all: all)
        XCTAssertEqual(b.expressionID, "stagg-26f")
        Batches.apply(Batches.Pick(base: "stagg", choice: .other, batch: "27A", proof: "128.4", age: "8"), to: &b, all: all)
        XCTAssertEqual(b.expressionID, "stagg")
        XCTAssertEqual(b.batch, "27A")
        XCTAssertEqual(b.proof, 128.4)
        XCTAssertEqual(b.age, 8)
        Batches.apply(Batches.Pick(base: "stagg", choice: .pick, proof: "131"), to: &b, all: all)
        XCTAssertEqual(b.expressionID, "stagg")
        XCTAssertEqual(b.batch, "")
        XCTAssertEqual(b.proof, 131)
    }

    func testBottlesMoveToTheirBatchWithTheirPours() {
        let s = store()
        let stagg = Catalog.bundled.expressions.first { $0.id == "stagg" }!
        XCTAssertEqual(stagg.line, "stagg")
        // a pick that is a batch code, and a batch typed by hand
        var a = BottleValue(expressionID: "stagg")
        a.pick = "26C"
        a.createdAt = Date()
        let aid = s.save(a)
        var b = BottleValue(expressionID: "stagg")
        b.batch = "Batch 26F"
        b.createdAt = Date()
        let bid = s.save(b)
        // a store pick stays on the base
        var c = BottleValue(expressionID: "stagg")
        c.pick = "Nestor"
        c.proof = 129
        c.createdAt = Date()
        let cid = s.save(c)
        XCTAssertEqual(s.data.bottleByID[aid]?.expressionID, "stagg-26c")
        XCTAssertEqual(s.data.bottleByID[aid]?.pick, "")
        XCTAssertEqual(s.data.bottleByID[bid]?.expressionID, "stagg-26f")
        XCTAssertEqual(s.data.bottleByID[bid]?.batch, "")
        XCTAssertEqual(s.data.bottleByID[cid]?.expressionID, "stagg")
        XCTAssertEqual(s.data.bottleByID[cid]?.proof, 129)
        let p = s.logPour(PourValue(bottleID: cid, expressionID: "stagg", oz: 1))
        s.updateBottle(cid) { $0.batch = "26C" }
        XCTAssertEqual(s.data.bottleByID[cid]?.expressionID, "stagg-26c")
        XCTAssertEqual(s.data.pours.first { $0.id == p }?.expressionID, "stagg-26c")
    }

    func testStaggBoughtBeforeLinesWas25B() {
        let s = store()
        var a = BottleValue(expressionID: "stagg")
        a.createdAt = Date(timeIntervalSince1970: 1_790_000_000)
        let id = s.save(a)
        XCTAssertEqual(s.data.bottleByID[id]?.expressionID, "stagg-25b")
    }

    func testShelfShowsAStorePicksOwnProof() {
        let s = store()
        var b = BottleValue(expressionID: "stagg")
        b.proof = 133.3
        b.createdAt = Date()
        s.save(b)
        XCTAssertEqual(s.shelf.entries.first { $0.id == "stagg" }?.expr.proof, 133.3)
    }

    func testBottleFiguresAreSanitized() {
        var b = BottleValue(expressionID: "stagg")
        b.proof = 900; b.age = -3; b.batch = String(repeating: "x", count: 100)
        let v = b.sanitized()
        XCTAssertEqual(v.proof, 200)
        XCTAssertNil(v.age)
        XCTAssertLessThanOrEqual(v.batch.count, 40)
    }
}
