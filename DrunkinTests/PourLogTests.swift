import XCTest
@testable import Drunkin

@MainActor
final class PourLogTests: XCTestCase {
    private func store() -> BarStore { BarStore(persistence: BarPersistence(inMemory: true)) }
    private let ids = Catalog.bundled.expressions.filter { $0.line == nil }.prefix(4).map(\.id)
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }()

    private func at(_ day: Int, _ hour: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    func testANightRunsPastMidnight() {
        let evening = PourValue(pouredAt: at(10, 22)), late = PourValue(pouredAt: at(11, 1)), next = PourValue(pouredAt: at(11, 19))
        let nights = PourLog.nights([evening, next, late], cal)
        XCTAssertEqual(nights.map(\.day), [at(11, 0), at(10, 0)])
        XCTAssertEqual(nights[1].pours.map(\.id), [late.id, evening.id])
        XCTAssertEqual(PourLog.title(at(10, 0), now: at(11, 2), cal), "Tonight")
        XCTAssertEqual(PourLog.title(at(10, 0), now: at(11, 12), cal), "Yesterday")
    }

    func testCalendarShowsTheBestRatingAndOnlyYourPours() {
        var d = BarData()
        d.pours = [PourValue(pouredAt: at(10, 20), rating: 6), PourValue(pouredAt: at(10, 21), rating: 8), PourValue(pouredAt: at(9, 20)),
                   PourValue(pouredAt: at(8, 20), rating: 9, personID: "someone")]
        // March 11, 2026 is a Wednesday.
        let cells = PourLog.calendar(d, weeks: 2, now: at(11, 20), cal)
        XCTAssertEqual(cells.count, 14)
        XCTAssertEqual(cells[0].day, at(1, 0), "starts on the week's first day")
        XCTAssertEqual(cells.filter(\.future).count, 3)
        XCTAssertEqual(cells.filter(\.logged).map(\.day), [at(9, 0), at(10, 0)])
        XCTAssertEqual(cells.first { $0.day == at(10, 0) }?.best, 8)
        XCTAssertNil(cells.first { $0.day == at(9, 0) }?.best)
    }

    func testSearchAndFilters() {
        let s = store()
        let friend = s.save(PersonValue(name: "Sample Friend"))
        let b = s.save(BottleValue(expressionID: ids[0]))
        let good = s.logPour(PourValue(bottleID: b, expressionID: ids[0], rating: 8.5, notes: "Orange peel", tags: ["cherry"]))
        let theirs = s.logPour(PourValue(bottleID: b, expressionID: ids[0], personID: friend))
        let out = s.logPour(PourValue(expressionID: ids[1], away: true, place: "Corner Tavern"))
        let rows = { (q: String, f: PourLog.Filter?) in Set(PourLog.rows(s.data, query: q, filter: f).map(\.id)) }
        XCTAssertEqual(rows("", nil), [good, theirs, out])
        XCTAssertEqual(rows("orange cherry", nil), [good])
        XCTAssertEqual(rows("sample", nil), [theirs])
        XCTAssertEqual(rows("tavern", nil), [out])
        XCTAssertEqual(rows(s.data.fullName(s.data.expression(ids[0])), nil), [good, theirs])
        XCTAssertEqual(rows("", .mine), [good, out])
        XCTAssertEqual(rows("", .person(friend)), [theirs])
        XCTAssertEqual(rows("", .top), [good])
        XCTAssertEqual(rows("", .notes), [good])
        XCTAssertEqual(rows("", .unrated), [out])
        XCTAssertEqual(PourLog.filters(s.data).map(\.label), ["Mine", "Sample Friend", "Rated", "8 and up", "With notes", "Not rated yet"])
    }

    func testPickerOffersWhatYouPouredLatelyThenYourUsualSize() {
        let s = store()
        let a = s.save(BottleValue(expressionID: ids[0])), b = s.save(BottleValue(expressionID: ids[1]))
        s.save(BottleValue(expressionID: ids[2]))
        s.logPour(PourValue(bottleID: a, expressionID: ids[0], pouredAt: at(1, 20), oz: 2))
        s.logPour(PourValue(bottleID: b, expressionID: ids[1], pouredAt: at(2, 20), oz: 1))
        s.logPour(PourValue(bottleID: a, expressionID: ids[0], pouredAt: at(3, 20), oz: 0.5, style: "cocktail"))
        s.logPour(PourValue(expressionID: ids[3], pouredAt: at(4, 20), oz: 1, away: true, place: "A friend’s"))
        XCTAssertEqual(PourLog.lately(s.data, shelf: s.shelf, limit: 5).map(\.id), [ids[0], ids[1]])
        XCTAssertEqual(PourLog.lately(s.data, shelf: s.shelf, limit: 1).map(\.id), [ids[0]])
        XCTAssertEqual(PourLog.usualOz(s.data, ids[0]), 2, "a cocktail's measure isn't your usual")
        XCTAssertNil(PourLog.usualOz(s.data, ids[3]))
        XCTAssertEqual(PourLog.hadOut(s.data).map(\.id), [ids[3]])
        XCTAssertEqual(PourLog.places(s.data), ["A friend’s", "A bar", "A sample", "A tasting"])
    }

    func testCatalogSearchPutsAWhiskeyBeforeItsBatches() {
        let s = store()
        XCTAssertTrue(s.catalogIndex.search("  ", limit: 40).isEmpty)
        guard let batch = s.data.expressions.first(where: { !Batches.isListed($0) }), let base = s.data.expression(batch.line) else { return XCTFail("no lines in the catalog") }
        let hits = s.catalogIndex.search(s.data.fullName(base), limit: 200)
        XCTAssertTrue(hits.contains { $0.id == base.id })
        let firstBatch = hits.firstIndex { !Batches.isListed($0) } ?? hits.count
        XCTAssertTrue(hits[firstBatch...].allSatisfy { !Batches.isListed($0) })
    }

    func testIdenticalBottlesAreOfferedOnce() {
        let s = store()
        let open = s.save(BottleValue(expressionID: ids[0], status: .open, fill: 0.4))
        s.save(BottleValue(expressionID: ids[0]))
        s.save(BottleValue(expressionID: ids[0]))
        s.save(BottleValue(expressionID: ids[0], sizeML: 375))
        s.save(BottleValue(expressionID: ids[0], status: .empty))
        let list = PourLog.bottles(s.data, of: ids[0], first: s.data.bottleByID[open]!)
        XCTAssertEqual(list.first?.id, open)
        XCTAssertEqual(list.count, 3)
    }

    func testUndoSealsTheBottleAgain() {
        let s = store()
        let b = s.save(BottleValue(expressionID: ids[0]))
        let before = s.data.bottleByID[b]!
        let p = s.logPour(PourValue(bottleID: b, expressionID: ids[0]))
        XCTAssertEqual(s.data.bottleByID[b]?.status, .open)
        s.undoLog(p, before: [before])
        XCTAssertTrue(s.data.pours.isEmpty)
        XCTAssertEqual(s.data.bottleByID[b]?.status, .sealed)
        XCTAssertNil(s.data.bottleByID[b]?.openedAt)
    }

    func testLogAgainPoursTheSameDrinkAndDeletedOnesComeBack() throws {
        let s = store()
        let a = s.save(BottleValue(expressionID: ids[0])), b = s.save(BottleValue(expressionID: ids[1]))
        let first = try XCTUnwrap(s.mix(cocktail: "Sample Sour", parts: [(a, 2), (b, 0.5)], rating: 9, notes: "good", personID: nil))
        let lead = try XCTUnwrap(s.data.pours.first { $0.id == first.leadID })
        let again = try XCTUnwrap(s.logAgain(lead))
        let copy = try XCTUnwrap(s.data.pours.first { $0.id == again.id })
        XCTAssertNil(copy.rating)
        XCTAssertEqual(copy.cocktail, "Sample Sour")
        XCTAssertEqual(s.mixParts(of: copy.id).map(\.oz), [0.5])
        let level = s.data.bottleByID[a]!.fill
        XCTAssertEqual(level, 1 - PourMath.ozToFill(4, ml: 750), accuracy: 0.003)

        let rows = [copy] + s.mixParts(of: copy.id)
        s.deletePour(copy.id)
        XCTAssertEqual(s.data.pours.count, 2)
        s.restorePours(rows)
        XCTAssertEqual(s.mixParts(of: copy.id).count, 1)
        XCTAssertEqual(s.data.bottleByID[a]!.fill, level, accuracy: 0.003)

        s.updateBottle(b) { $0.status = .empty }
        XCTAssertNil(s.logAgain(lead), "not without everything in it")
        XCTAssertNil(s.logAgain(PourValue(expressionID: ids[0], away: true)))
    }
}
