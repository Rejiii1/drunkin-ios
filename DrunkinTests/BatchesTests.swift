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
        XCTAssertEqual(Batches.name("1172"), "Cask 1172")
        XCTAssertEqual(Batches.name("12"), "Batch 12")
        // an old code in another style goes last, not first
        XCTAssertEqual(order(["A126", "H-40", "C925"]), ["A126", "C925", "H-40"])
    }

    func testThePickerListsEachBatchByAName() {
        let all = Catalog.bundled.expressions
        func labels(_ base: String) -> [String] {
            let b = all.first { $0.id == base }
            return Batches.of(all, base: base).map { Batches.label($0, base: b) }
        }
        XCTAssertTrue(labels("stagg").contains("Batch 26C"))
        XCTAssertTrue(labels("george-t-stagg").contains("2025 release"))
        XCTAssertTrue(labels("elijah-craig-barrel-proof").contains("Batch C925"))
        XCTAssertTrue(labels("the-reveries-rare-release-rye").contains { $0.contains("Eleventh Hour") })
        XCTAssertEqual(labels("the-reveries-raven").first, "Batch VI")
        XCTAssertTrue(labels("the-reveries-murder-of-crows").contains("No. 21 (Cask in Point, Pour tu Madre)"))
        XCTAssertTrue(labels("the-reveries-the-deep").contains("Tide 1"))
        XCTAssertTrue(labels("the-reveries-dread").contains("Batch SVI-1 (Small Victories Imports)"))
        XCTAssertEqual(labels("the-reveries-murder-of-crows").last, "No. 1 (T8KE)")
        XCTAssertTrue(labels("the-reveries-single-barrel-8-year").contains("Nightfall (Whelan's Liquors) · Cask 27388"))
        XCTAssertTrue(labels("the-reveries-single-barrel-8-year").contains("Austin Bourbon Junkies"))
        for base in Set(all.compactMap(\.line)) {
            let l = labels(base)
            XCTAssertEqual(Set(l).count, l.count, "\(base) lists two batches the same: \(l)")
            XCTAssertFalse(l.contains(""), base)
        }
    }

    func testABottleOfAnyWhiskeyCanCarryItsOwnCaskAndProof() {
        let single = ExpressionInfo(id: "sb", brand: "x", name: "Single Barrel", proof: 110, batch: "7")
        var b = BottleValue(expressionID: "sb")
        var f = BottleFigures()
        f.batch = " 1423 "; f.proof = "118,4"; f.age = ""
        f.apply(to: &b, expr: single)
        XCTAssertEqual(b.batch, "1423")
        XCTAssertEqual(b.proof, 118.4)
        XCTAssertNil(b.age)
        XCTAssertEqual(Batches.withBottle(single, b).proof, 118.4)
        // a line's bottle takes its figures from the batch picker instead
        var c = BottleValue(expressionID: "stagg")
        f.apply(to: &c, expr: ExpressionInfo(id: "stagg", brand: "stagg", name: "Stagg", line: "stagg"))
        XCTAssertEqual(c.batch, "")
        XCTAssertNil(c.proof)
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

    func testSingleBarrelYearsListPicksByName() {
        let all = Catalog.bundled.expressions
        let base = all.first { $0.id == "the-reveries-single-barrel-8-year" }
        XCTAssertTrue(Batches.arePicks(base))
        XCTAssertFalse(Batches.arePicks(all.first { $0.id == "stagg" }))
        let labels = Batches.listed(all, base: base).map { Batches.label($0, base: base) }
        XCTAssertEqual(labels, labels.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        let hit = Batches.start(base, all: all, search: "reveries nightfall")
        XCTAssertEqual(hit?.choice, .batch("the-reveries-sb-8-nightfall"))
        XCTAssertEqual(Batches.start(base, all: all)?.choice, .other)
    }

    func testEveryFormerBatchIsInTheCatalog() {
        let all = Catalog.bundled.expressions
        for (base, former) in Batches.formerBatch {
            XCTAssertNotNil(Batches.of(all, base: base).first { Batches.code($0.batch) == Batches.code(former.batch) }, base)
        }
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
