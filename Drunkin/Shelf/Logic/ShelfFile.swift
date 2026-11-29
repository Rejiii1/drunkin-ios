import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The shelf as a file, for backups and moving to another phone. JSON.
struct ShelfFile: Codable {
    static let format = "drunkin.shelf"
    static let currentVersion = 1

    var format = ShelfFile.format
    var version = ShelfFile.currentVersion
    var exportedAt = Date()
    var bottles: [BottleFacts] = []
    var wishlist: [WishFacts] = []

    static func encode(_ file: ShelfFile) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(file)
    }

    static func decode(_ data: Data) throws -> ShelfFile {
        guard data.count <= Limits.fileBytes else { throw ShelfImportError.tooBig }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let file = try? dec.decode(ShelfFile.self, from: data), file.format == ShelfFile.format else {
            throw ShelfImportError.notAShelf
        }
        guard file.version <= ShelfFile.currentVersion else { throw ShelfImportError.newerVersion }
        return file.sanitized()
    }

    func sanitized() -> ShelfFile {
        var f = self
        var seen = Set<UUID>()
        f.bottles = bottles.prefix(ShelfRules.bottleLimit).compactMap { b in
            guard seen.insert(b.id).inserted else { return nil }
            return b.sanitized()
        }
        seen = []
        f.wishlist = wishlist.prefix(ShelfRules.wishLimit).compactMap { w in
            guard seen.insert(w.id).inserted else { return nil }
            return w.sanitized()
        }
        return f
    }
}

enum ShelfImportError: LocalizedError {
    case notAShelf, newerVersion, tooBig

    var errorDescription: String? {
        switch self {
        case .notAShelf: "That isn't a Drunkin shelf file."
        case .newerVersion: "That shelf was saved by a newer version of Drunkin. Update the app and try again."
        case .tooBig: "That file is too big to be a shelf."
        }
    }
}

extension BottleFacts {
    func sanitized() -> BottleFacts {
        var b = self
        b.name = Sanitize.line(name, max: Limits.title)
        b.distillery = Sanitize.line(distillery, max: Limits.title)
        b.proof = Sanitize.proof(proof)
        if let a = ageYears, a.isFinite, a > 0, a <= 100 { b.ageYears = (a * 10).rounded() / 10 } else { b.ageYears = nil }
        b.sizeML = min(max(sizeML, 50), 5_000)
        b.fill = ShelfRules.snapFill(fill)
        b.rating = Sanitize.score(rating)
        if let p = price, p.isFinite, p > 0, p < 1_000_000 { b.price = (p * 100).rounded() / 100 } else { b.price = nil }
        b.store = Sanitize.line(store, max: Limits.title)
        b.notes = Sanitize.paragraph(notes)
        b.liquidHex = Color.isHex(liquidHex) ? liquidHex : ""
        if status == .sealed { b.fill = 1 }
        if status == .finished { b.fill = 0 }
        return b
    }
}

extension WishFacts {
    func sanitized() -> WishFacts {
        var w = self
        w.name = Sanitize.line(name, max: Limits.title)
        w.distillery = Sanitize.line(distillery, max: Limits.title)
        w.notes = Sanitize.paragraph(notes, max: 600)
        return w
    }
}

extension Color {
    static func isHex(_ s: String) -> Bool {
        s.count == 7 && s.first == "#" && s.dropFirst().allSatisfy(\.isHexDigit)
    }

    init?(hexString s: String) {
        guard Color.isHex(s), let v = UInt32(s.dropFirst(), radix: 16) else { return nil }
        self.init(hex: v)
    }
}

/// Lets ShareLink hand the shelf to Files, AirDrop or Messages.
struct ShelfExport: Transferable {
    var data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let name = "Drunkin Shelf \(Date().formatted(.iso8601.year().month().day())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try export.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
