import CloudKit
import CryptoKit
import Foundation
import Observation
import os

// The bottles the app draws and lists: each whiskey's pictures and meshes, and the catalog that goes
// with them. A build ships with all of them; bottles drawn after it arrive from the app's public
// iCloud database (web-embed/kit publishes them there), so a new bottle needs no app update. Only
// Apple's servers are involved, and nothing about you or your bar is sent.

/// Everything one publish holds (web-embed/kit/packs.mjs).
struct BottleIndex: Decodable {
    struct Pack: Decodable { var files: [String]; var bytes: Int }

    var format: Int
    /// Seconds since 1970; higher is newer.
    var made: Int
    var manifest: BottleKit.Manifest
    var catalog: CatalogFile
    var packs: [String: Pack]
}

/// One bottle's or shape's files, as published.
enum BottlePack {
    enum Problem: Error { case unreadable }

    /// Files are named by their content: anything whose name doesn't match is refused.
    static func files(_ packed: Data) throws -> [(name: String, data: Data)] {
        let raw = try inflate(packed)
        var out: [(String, Data)] = []
        var at = raw.startIndex
        func take(_ n: Int) throws -> Data {
            guard n >= 0, n <= raw.endIndex - at else { throw Problem.unreadable }
            defer { at += n }
            return raw.subdata(in: at..<(at + n))
        }
        func number() throws -> Int { try Int(take(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }
        while at < raw.endIndex {
            let nameLength = try number(), size = try number()
            let name = String(decoding: try take(nameLength), as: UTF8.self)
            let data = try take(size)
            guard isName(name), name.hasPrefix(hash(data)) else { throw Problem.unreadable }
            out.append((name, data))
        }
        return out
    }

    static func inflate(_ data: Data) throws -> Data { try (data as NSData).decompressed(using: .zlib) as Data }

    static func isName(_ s: String) -> Bool { s.wholeMatch(of: #/[0-9a-f]{32}\.(bin|webp)/#) != nil }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// The library in use, and where its files are. Safe from any thread.
enum BottleShelf {
    struct Library {
        var made: Int
        var manifest: BottleKit.Manifest?
        var catalog: CatalogFile
        /// Shapes this build's room compiler doesn't know, or knows differently.
        var layouts: [String: String] = [:]
    }

    /// The kit format this version reads. Newer ones are published separately (packs.mjs FORMAT).
    static let format = 1

    private struct Kit: Decodable { var made: Int }
    /// What was worked out about the saved library when it was put in place.
    private struct Note: Codable { var build: String; var made: Int; var layouts: [String: String] }

    static let bundleRoot: URL? = Bundle.main.url(forResource: "BottleKit", withExtension: nil)

    private static let home: URL = {
        var d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BottleLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("files"), withIntermediateDirectories: true)
        // It can all be fetched again.
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? d.setResourceValues(v)
        return d
    }()
    private static var downloads: URL { home.appendingPathComponent("files", isDirectory: true) }
    private static var indexURL: URL { home.appendingPathComponent("library.json") }
    private static var noteURL: URL { home.appendingPathComponent("note.json") }
    private static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }

    private static let box = OSAllocatedUnfairLock(uncheckedState: load())

    static var current: Library { box.withLockUnchecked { $0 } }

    /// Where a mesh (.bin) or picture (.webp) is: downloaded, or in the app.
    static func url(_ file: String) -> URL? {
        let mine = downloads.appendingPathComponent(file)
        if FileManager.default.fileExists(atPath: mine.path) { return mine }
        return bundled(file)
    }

    private static func bundled(_ file: String) -> URL? {
        bundleRoot?.appendingPathComponent(file.hasSuffix(".bin") ? "meshes" : "art").appendingPathComponent(file)
    }

    static func has(_ file: String) -> Bool { url(file).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    // MARK: Loading

    private static func bundledManifest() -> BottleKit.Manifest? { bundleRoot.flatMap { read(BottleKit.Manifest.self, $0.appendingPathComponent("manifest.json")) } }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// The saved library if it's newer than the app's own.
    private static func load() -> Library {
        guard let root = bundleRoot else { return Library(made: 0, manifest: nil, catalog: Catalog.bundled) }
        let made = read(Kit.self, root.appendingPathComponent("kit.json"))?.made ?? 0
        if let note = read(Note.self, noteURL), note.made > made, let saved = read(BottleIndex.self, indexURL) {
            if note.build == build, note.made == saved.made {
                return Library(made: saved.made, manifest: saved.manifest, catalog: saved.catalog, layouts: note.layouts)
            }
            // The app was updated since: files the saved library took from the old one may be gone.
            if usable(saved), let l = try? keep(saved) { return l }
        }
        return Library(made: made, manifest: bundledManifest(), catalog: Catalog.bundled)
    }

    /// A library that's readable by this version and has every file it needs.
    static func usable(_ index: BottleIndex) -> Bool {
        index.format == format && index.catalog.expressions.count >= 100 && index.manifest.shapes["classic"] != nil
            && index.manifest.files.allSatisfy(has)
    }

    private static func keep(_ index: BottleIndex) throws -> Library {
        let known = bundledManifest()?.shapes ?? [:]
        let layouts = index.manifest.shapes.compactMapValues(\.layout).filter { known[$0.key]?.layout != $0.value }
        try JSONEncoder().encode(Note(build: build, made: index.made, layouts: layouts)).write(to: noteURL, options: .atomic)
        return Library(made: index.made, manifest: index.manifest, catalog: index.catalog, layouts: layouts)
    }

    // MARK: Updating

    static func save(_ files: [(name: String, data: Data)]) throws {
        for f in files { try f.data.write(to: downloads.appendingPathComponent(f.name), options: .atomic) }
    }

    /// Puts a fetched library in place, now and for the next launches.
    static func activate(_ index: BottleIndex, json: Data) throws {
        guard usable(index) else { throw BottlePack.Problem.unreadable }
        try json.write(to: indexURL, options: .atomic)
        let library = try keep(index)
        box.withLockUnchecked { $0 = library }
    }

    /// Deletes downloads the library in use doesn't need, or that the app now has itself.
    static func tidy() {
        let needed = Set(current.manifest?.files ?? [])
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: downloads.path)) ?? [] {
            if needed.contains(f), let b = bundled(f), !fm.fileExists(atPath: b.path) { continue }
            try? fm.removeItem(at: downloads.appendingPathComponent(f))
        }
    }
}

/// Looks for new bottles and fetches them.
@MainActor @Observable
final class BottleLibrary {
    static let shared = BottleLibrary()

    enum Status: Equatable { case idle, checking, fetching(Double), upToDate, needsWiFi, failed }

    private(set) var status: Status = .idle
    private(set) var made = BottleShelf.current.made
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var running = false
    /// The download under way is too big for cellular.
    @ObservationIgnored private var heldForWiFi = false

    /// Builds without the bottles (tests, forks) have no iCloud to ask either.
    static let isAvailable = BottleShelf.bundleRoot != nil && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil

    /// More than this waits for Wi-Fi.
    private static let cellularLimit = 30_000_000
    private static let type = "BottleFile"

    var updated: Date? { made > 0 ? Date(timeIntervalSince1970: TimeInterval(made)) : nil }

    /// `asked`: someone tapped the button; otherwise at most every 15 minutes.
    func refresh(asked: Bool = false) async {
        guard Self.isAvailable, !running else { return }
        if !asked, let l = lastCheck, Date().timeIntervalSince(l) < 15 * 60 { return }
        running = true
        defer { running = false }
        status = .checking
        heldForWiFi = false
        do {
            if try await fetch() {
                made = BottleShelf.current.made
                BarStore.shared.catalogChanged()
            }
            lastCheck = Date()
            status = .upToDate
            Task.detached(priority: .background) { BottleShelf.tidy() }
        } catch let e as CKError where e.code == .networkUnavailable && heldForWiFi {
            status = .needsWiFi
        } catch {
            // Offline, say. The next time the app opens tries again.
            status = .failed
        }
    }

    /// True when there was something new.
    private func fetch() async throws -> Bool {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String else { return false }
        let db = CKContainer(identifier: id).publicCloudDatabase
        let head = CKRecord.ID(recordName: "current-v\(BottleShelf.format)")
        do {
            let r = try await Self.records([head], keys: ["made"], from: db, cellular: true)
            guard let newest = r.first?["made"] as? Int, newest > BottleShelf.current.made else { return false }
        } catch let e as CKError where e.code == .unknownItem {
            return false // Nothing published yet.
        }
        guard let record = try await Self.records([head], keys: ["data"], from: db, cellular: true).first else { return false }
        let (index, json, packs) = try await Task.detached(priority: .utility) {
            let json = try BottlePack.inflate(try Self.data(record))
            let index = try JSONDecoder().decode(BottleIndex.self, from: json)
            let missing = Set(index.manifest.files.filter { !BottleShelf.has($0) })
            return (index, json, index.packs.filter { !missing.isDisjoint(with: $0.value.files) })
        }.value

        let total = packs.values.reduce(0) { $0 + $1.bytes }
        let cellular = total <= Self.cellularLimit
        heldForWiFi = !cellular
        var done = 0
        status = .fetching(0)
        let ids = packs.keys.sorted()
        for start in stride(from: 0, to: ids.count, by: 20) {
            let some = ids[start..<min(start + 20, ids.count)]
            let got = try await Self.records(some.map { CKRecord.ID(recordName: "pack-\($0)") }, keys: ["data"], from: db, cellular: cellular)
            try await Task.detached(priority: .utility) {
                for r in got { try BottleShelf.save(BottlePack.files(try Self.data(r))) }
            }.value
            done += some.reduce(0) { $0 + (packs[$1]?.bytes ?? 0) }
            status = .fetching(Double(done) / Double(max(total, 1)))
        }
        try await Task.detached(priority: .utility) { try BottleShelf.activate(index, json: json) }.value
        return true
    }

    /// Every record asked for, or an error.
    nonisolated private static func records(_ ids: [CKRecord.ID], keys: [String], from db: CKDatabase, cellular: Bool) async throws -> [CKRecord] {
        let how = CKOperation.Configuration()
        how.allowsCellularAccess = cellular
        how.qualityOfService = .utility
        how.timeoutIntervalForRequest = 30
        how.timeoutIntervalForResource = 300
        return try await db.configuredWith(configuration: how) { db in
            let found = try await db.records(for: ids, desiredKeys: keys)
            return try ids.map { id in
                guard let r = found[id] else { throw CKError(.unknownItem) }
                return try r.get()
            }
        }
    }

    nonisolated private static func data(_ r: CKRecord) throws -> Data {
        guard let url = (r["data"] as? CKAsset)?.fileURL else { throw BottlePack.Problem.unreadable }
        return try Data(contentsOf: url)
    }
}
