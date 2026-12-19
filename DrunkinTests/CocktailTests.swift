import XCTest
@testable import Drunkin

@MainActor
final class CocktailTests: XCTestCase {
    private func store() -> BarStore { BarStore(persistence: BarPersistence(inMemory: true)) }

    func testBookLoadsAndEveryLineIsKnown() throws {
        let book = Cocktails.book
        XCTAssertGreaterThan(book.recipes.count, 100)
        XCTAssertEqual(Set(book.recipes.map(\.id)).count, book.recipes.count, "recipe ids are unique")
        for r in book.recipes {
            XCTAssertFalse(r.base.isEmpty, r.id)
            for t in r.base { XCTAssertNotNil(SpiritKind(rawValue: t), "\(r.id) base \(t)") }
            for l in r.spec {
                XCTAssertTrue(Cocktails.ingredientByID[l.id] != nil || Cocktails.staples.contains(l.id) || l.id.hasPrefix("~"), "\(r.id): \(l.id)")
                XCTAssertTrue(l.oz != nil || l.text != nil, "\(r.id): \(l.id) has an amount")
            }
        }
        for i in book.ingredients {
            for p in [i.shelf?.name, i.shelf?.not].compactMap({ $0 }) {
                XCTAssertNoThrow(try NSRegularExpression(pattern: p, options: .caseInsensitive), i.id)
            }
        }
    }

    func testPourOzReadsMeasuresAndSkipsDashes() {
        XCTAssertEqual(Cocktails.pourOz(SpecLine(id: "x", oz: 0.75)), 0.75)
        XCTAssertEqual(Cocktails.pourOz(SpecLine(id: "x", text: "4 oz, cold")), 4)
        XCTAssertEqual(Cocktails.pourOz(SpecLine(id: "x", text: "1 barspoon")), 0.125)
        XCTAssertEqual(Cocktails.pourOz(SpecLine(id: "x", text: "rinse")), 0.125)
        XCTAssertEqual(Cocktails.pourOz(SpecLine(id: "x", text: "2 dashes")), 0)
        XCTAssertEqual(Cocktails.amountLabel(SpecLine(id: "x", text: "2 dashes"), n: 3), "6 dashes")
        XCTAssertEqual(Cocktails.ozText(1.5), "1½ oz")
        XCTAssertEqual(Cocktails.ozText(0.75), "¾ oz")
    }

    /// A Paper Plane: bourbon, Aperol and Amaro Nonino off the shelf, lemon from the pantry.
    private func paperPlaneBar() -> (BarStore, bourbon: String, aperol: String, nonino: String) {
        let s = store()
        let bt = s.save(BottleValue(expressionID: "buffalo-trace", status: .open, fill: 0.5))
        let ap = s.save(BottleValue(expressionID: "aperol"))
        let no = s.save(BottleValue(expressionID: "amaro-nonino-quintessentia", status: .open, fill: 0.04))
        return (s, bt, ap, no)
    }

    func testShelfBottlesCountAsIngredientsAndPantryFillsTheRest() throws {
        let (s, _, _, _) = paperPlaneBar()
        let r = try XCTUnwrap(Cocktails.recipeByID["paper-plane"])
        var item = Cocktails.menu(s.shelf.entries, pantry: s.pantry, recipes: [r]).first
        XCTAssertEqual(item?.missing, ["lemon"])
        XCTAssertEqual(item?.ready, false)
        XCTAssertEqual(Cocktails.bestBuy(Cocktails.menu(s.shelf.entries, pantry: s.pantry, recipes: [r]))?.id, "lemon")

        s.togglePantry("lemon")
        XCTAssertEqual(s.pantry, ["lemon"])
        item = Cocktails.menu(s.shelf.entries, pantry: s.pantry, recipes: [r]).first
        XCTAssertEqual(item?.ready, true)
        XCTAssertEqual(item?.bottles.first?.entry.expr.id, "buffalo-trace")
        XCTAssertEqual(Set(item?.uses.map(\.expr.id) ?? []), ["aperol", "amaro-nonino-quintessentia"])

        let aperol = try XCTUnwrap(s.shelf.entries.first { $0.expr.id == "aperol" })
        let forAperol = Cocktails.recipes(for: aperol, pantry: s.pantry, entries: s.shelf.entries, recipes: Cocktails.book.recipes)
        XCTAssertTrue(forAperol.contains { $0.recipe.id == "paper-plane" && !$0.asBase })
    }

    func testMakingADrinkPoursFromEveryBottleAndDeletingPutsItBack() throws {
        let (s, bt, ap, no) = paperPlaneBar()
        let r = try XCTUnwrap(Cocktails.recipeByID["paper-plane"])
        let base = try XCTUnwrap(s.shelf.entries.first { $0.expr.id == "buffalo-trace" })
        let parts = Cocktails.parts(r, base: base, n: 2, picks: [:], entries: s.shelf.entries)
        XCTAssertEqual(parts.map(\.bottle.id), [bt, ap, no])
        XCTAssertEqual(parts.map(\.oz), [1.5, 1.5, 1.5])

        let out = try XCTUnwrap(s.mix(cocktail: r.id, parts: parts.map { ($0.bottle.id, $0.oz) }, rating: 8, notes: "bright", personID: nil))
        XCTAssertEqual(out.dry, [no], "the near-empty Nonino ran dry")

        let pours = s.data.pours
        XCTAssertEqual(pours.count, 3)
        let lead = try XCTUnwrap(pours.first { $0.id == out.leadID })
        XCTAssertNil(lead.mixID)
        XCTAssertEqual(lead.rating, 8)
        XCTAssertEqual(lead.cocktail, "paper-plane")
        XCTAssertEqual(s.mixParts(of: lead.id).count, 2)
        XCTAssertTrue(pours.allSatisfy { $0.style == "cocktail" && $0.cocktail == "paper-plane" })

        let level = { (id: String) in s.data.bottleByID[id]!.fill }
        XCTAssertEqual(level(bt), 0.5 - PourMath.ozToFill(1.5, ml: 750), accuracy: 0.0001)
        XCTAssertEqual(s.data.bottleByID[ap]?.status, .open, "a sealed bottle gets opened")
        XCTAssertEqual(level(ap), 1 - PourMath.ozToFill(1.5, ml: 750), accuracy: 0.0001)
        XCTAssertEqual(level(no), 0)
        XCTAssertEqual(Cocktails.made(s.data)["paper-plane"]?.rating, 8)

        s.deletePour(lead.id)
        XCTAssertTrue(s.data.pours.isEmpty, "the whole drink comes off the log")
        XCTAssertEqual(level(bt), 0.5, accuracy: 0.0001)
        XCTAssertEqual(level(ap), 1, accuracy: 0.0001)
    }

    func testDrinkForSomeoneElseStaysOutOfYourStats() throws {
        let (s, bt, ap, _) = paperPlaneBar()
        let friend = s.save(PersonValue(name: "Sample Friend"))
        s.mix(cocktail: "paper-plane", parts: [(bt, 0.75), (ap, 0.75)], rating: 3, notes: "", personID: friend)
        XCTAssertTrue(s.data.pours.allSatisfy { $0.personID == friend })
        XCTAssertNil(s.shelf.entries.first { $0.expr.id == "buffalo-trace" }?.stats)
        XCTAssertNil(Cocktails.made(s.data)["paper-plane"]?.rating)
    }

    func testYourRecipesAreCleanedAndKeepTheirOwnIDs() throws {
        let s = store()
        var r = Recipe.blank
        r.name = "  House Sour "
        r.spec = [SpecLine(id: "lemon", oz: 0.75), SpecLine(id: "not-a-thing", oz: 1), SpecLine(id: "~Smoked syrup", text: "1 barspoon")]
        let id = try XCTUnwrap(s.saveCocktail(r))
        XCTAssertEqual(id, "my-house-sour")
        let saved = try XCTUnwrap(s.recipe(id))
        XCTAssertEqual(saved.name, "House Sour")
        XCTAssertEqual(saved.spec.map(\.id), ["lemon", "~Smoked syrup"])
        XCTAssertTrue(saved.isCustom)

        let second = try XCTUnwrap(s.saveCocktail(r))
        XCTAssertEqual(second, "my-house-sour-2", "a second one with the same name doesn't overwrite")

        s.toggleFavorite(id)
        XCTAssertEqual(s.favoriteCocktails, [id])
        s.deleteCocktail(id)
        XCTAssertNil(s.recipe(id))
        XCTAssertTrue(s.favoriteCocktails.isEmpty)
    }

    func testTonightIsStableForTheEvening() {
        let r = Cocktails.book.recipes.prefix(5).map { MenuItem(recipe: $0, bottles: [], missing: [], uses: [], ready: true) }
        let evening = Date(timeIntervalSince1970: 1_766_000_000)
        XCTAssertEqual(Cocktails.tonight(r, at: evening)?.id, Cocktails.tonight(r, at: evening.addingTimeInterval(3600))?.id)
    }
}
