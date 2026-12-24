import XCTest
@testable import Drunkin

/// Packs made by web-embed/kit/packs.mjs, as the app reads them.
final class BottleLibraryTests: XCTestCase {
    private func packed(_ s: String) -> Data { Data(base64Encoded: s)! }

    func testReadsAPack() throws {
        let files = try BottlePack.files(packed("BcFBDsIwDATAvXDgFxzKtapjuyTP2VhOhRQhRJH4PjMLgAsA0UKhNolIqRLWNpYw9c3boxRZ+/N1TJ7nHcAVACN8H7QxKs28M4ZWzT1DUpuP9Zf9Pdlz3vj5/gE="))
        XCTAssertEqual(files.map(\.name), ["132a1a391cce181c490a2c4350597221.bin", "acc56fa4ff8a445bacf383e6ec1e395f.webp"])
        XCTAssertEqual(files.map { String(decoding: $0.data, as: UTF8.self) }, ["glass", "label art"])
    }

    func testRefusesAFileThatIsNotWhatItsNameSays() {
        XCTAssertThrowsError(try BottlePack.files(packed("BcFBCgIxDAXQv5mFt3AxbodJ04ztcX5DIkIRUUHw9L63AlgAiBYKtYt7SBOvfWfxqrZbv5Yi27g/bpPv3wXACQDd7UjWzMZabdBTm8YRLqHdcvvGeE6OmGe+Pn8=")))
    }

    func testRefusesOtherNamesAndCutOffPacks() throws {
        XCTAssertThrowsError(try BottlePack.files(packed("42aAAD09/dSyzBy9pMw8AA==")))
        let cut = try (Data([200, 0, 0, 0, 1, 0, 0, 0, 65]) as NSData).compressed(using: .zlib) as Data
        XCTAssertThrowsError(try BottlePack.files(cut))
        XCTAssertFalse(BottlePack.isName("../132a1a391cce181c490a2c4350597221.bin"))
        XCTAssertFalse(BottlePack.isName("132A1a391cce181c490a2c4350597221.bin"))
    }

    func testReadsAnIndexAndRefusesOneItCannotDraw() throws {
        let json = """
        {"format":1,"made":1798140024,"packs":{"p1":{"files":["a.bin"],"bytes":12}},
         "catalog":{"format":"drunkin.catalog","version":1,"companies":[],"brands":[],"collections":[],
                    "expressions":[{"id":"x","brand":"b","name":"X","type":"bourbon"}]},
         "manifest":{"version":1,
           "shapes":{"classic":{"key":"classic","layout":"{\\"key\\":\\"classic\\"}","height":1,"maxR":0.1,"fill":[0.02,0.7],"fillHeights":[0,1],
             "tint":null,"shelfLiquid":null,"shelfLabel":null,"labelCenterBack":false,"labelDarkBack":false,
             "cap":{"kind":"cork","glass":false,"figureColor":null},"labelAspect":1,"bandAspect":null,"meshes":{"glass":"a.bin"}}},
           "expressions":{"x":{"id":"x","shape":"classic","liquid":"#c4681c","labelClear":true,"bandClear":true,"capColor":null,
             "collarColor":"#141210","tagKind":null,"label":"b.webp","band":null,"tag":null,"cap":null,
             "batches":{"24A":{"label":"c.webp"}},"bottle2dEmpty":"d.webp","bottle2dFull":"e.webp"}}}}
        """
        let index = try JSONDecoder().decode(BottleIndex.self, from: Data(json.utf8))
        XCTAssertEqual(index.made, 1_798_140_024)
        XCTAssertEqual(index.packs["p1"]?.files, ["a.bin"])
        XCTAssertEqual(Set(index.manifest.files), ["a.bin", "b.webp", "c.webp", "d.webp", "e.webp"])
        XCTAssertEqual(index.catalog.expressions.map(\.id), ["x"])
        // None of its files are here, and the catalog is nearly empty.
        XCTAssertFalse(BottleShelf.usable(index))
        XCTAssertThrowsError(try BottleShelf.activate(index, json: Data(json.utf8)))
        XCTAssertEqual(Catalog.current.expressions.count, Catalog.bundled.expressions.count)
    }

    func testWithoutDownloadsTheAppUsesItsOwnCatalog() {
        XCTAssertFalse(Catalog.current.expressions.isEmpty)
        XCTAssertEqual(Catalog.current.expressions.map(\.id), Catalog.bundled.expressions.map(\.id))
        XCTAssertFalse(BottleLibrary.isAvailable)
    }
}
