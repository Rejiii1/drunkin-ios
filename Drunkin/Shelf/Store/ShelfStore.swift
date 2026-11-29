import CloudKit
import CoreData
import Foundation

/// Owns the shelf's Core Data stack. With iCloud signed in, the store is
/// mirrored to the user's private CloudKit database by
/// NSPersistentCloudKitContainer, so the shelf follows them to every device.
/// Without iCloud it's a local store at the same path, so signing in later
/// starts syncing what's there.
final class ShelfPersistence {
    enum Mode: Equatable { case iCloud, localOnly, inMemory }

    let container: NSPersistentContainer
    let mode: Mode

    var context: NSManagedObjectContext { container.viewContext }

    static let shared = ShelfPersistence()

    init(inMemory: Bool = false) {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String
        let validID = (id?.isEmpty == false && id?.contains("$(") == false) ? id : nil

        if inMemory || isTesting {
            container = ShelfPersistence.memoryContainer()
            mode = .inMemory
            return
        }

        let url = ShelfPersistence.storeURL()
        if let validID, FileManager.default.ubiquityIdentityToken != nil {
            let c = NSPersistentCloudKitContainer(name: "Shelf", managedObjectModel: ShelfModel.model)
            let d = ShelfPersistence.description(url)
            let options = NSPersistentCloudKitContainerOptions(containerIdentifier: validID)
            options.databaseScope = .private
            d.cloudKitContainerOptions = options
            c.persistentStoreDescriptions = [d]
            var failed = false
            c.loadPersistentStores { _, error in if error != nil { failed = true } }
            if !failed {
                container = c
                mode = .iCloud
                ShelfPersistence.configure(c.viewContext)
                ShelfPersistence.initializeSchemaIfDevelopment(containerID: validID)
                return
            }
        }

        let c = NSPersistentContainer(name: "Shelf", managedObjectModel: ShelfModel.model)
        c.persistentStoreDescriptions = [ShelfPersistence.description(url)]
        var failed = false
        c.loadPersistentStores { _, error in if error != nil { failed = true } }
        if failed {
            container = ShelfPersistence.memoryContainer()
            mode = .inMemory
        } else {
            container = c
            mode = .localOnly
            ShelfPersistence.configure(c.viewContext)
        }
    }

    static var cloudKitEnvironment: String {
        Bundle.main.object(forInfoDictionaryKey: "CloudKitEnvironment") as? String ?? "Production"
    }

    private static func memoryContainer() -> NSPersistentContainer {
        let c = NSPersistentContainer(name: "Shelf", managedObjectModel: ShelfModel.model)
        let d = NSPersistentStoreDescription()
        d.type = NSInMemoryStoreType
        c.persistentStoreDescriptions = [d]
        c.loadPersistentStores { _, _ in }
        configure(c.viewContext)
        return c
    }

    /// In a Development-environment build, pushes every record type and field to
    /// CloudKit once, so the schema can be deployed to Production from the
    /// CloudKit Console. Never runs in Production builds.
    private static func initializeSchemaIfDevelopment(containerID: String) {
        guard cloudKitEnvironment == "Development" else { return }
        let key = "shelf.cloudkit.schemaInitialized"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        // A separate, throwaway store so initialization doesn't race the app's own mirroring.
        DispatchQueue.global(qos: .utility).async {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-schema-\(UUID().uuidString).sqlite")
            let c = NSPersistentCloudKitContainer(name: "ShelfSchemaInit", managedObjectModel: ShelfModel.model)
            let d = NSPersistentStoreDescription(url: url)
            d.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            let options = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
            options.databaseScope = .private
            d.cloudKitContainerOptions = options
            d.shouldAddStoreAsynchronously = false
            c.persistentStoreDescriptions = [d]
            var loadError: Error?
            c.loadPersistentStores { _, error in loadError = error }
            if loadError == nil, (try? c.initializeCloudKitSchema(options: [])) != nil {
                UserDefaults.standard.set(true, forKey: key)
            }
            for store in c.persistentStoreCoordinator.persistentStores {
                try? c.persistentStoreCoordinator.remove(store)
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func storeURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("shelf.sqlite")
    }

    private static func description(_ url: URL) -> NSPersistentStoreDescription {
        let d = NSPersistentStoreDescription(url: url)
        d.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        d.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        d.setOption(FileProtectionType.completeUntilFirstUserAuthentication as NSObject, forKey: NSPersistentStoreFileProtectionKey)
        return d
    }

    private static func configure(_ context: NSManagedObjectContext) {
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    }
}

/// All shelf writes go through here.
@MainActor
final class ShelfStore {
    let persistence: ShelfPersistence
    var context: NSManagedObjectContext { persistence.context }

    init(persistence: ShelfPersistence) {
        self.persistence = persistence
    }

    static let shared = ShelfStore(persistence: .shared)

    var syncsWithICloud: Bool { persistence.mode == .iCloud }

    // MARK: Reads

    func allBottles() -> [ShelfBottle] {
        (try? context.fetch(NSFetchRequest<ShelfBottle>(entityName: "ShelfBottle"))) ?? []
    }

    func allWishes() -> [WishItem] {
        (try? context.fetch(NSFetchRequest<WishItem>(entityName: "WishItem"))) ?? []
    }

    func bottle(_ id: UUID) -> ShelfBottle? {
        let r = NSFetchRequest<ShelfBottle>(entityName: "ShelfBottle")
        r.predicate = NSPredicate(format: "uuid == %@", id as CVarArg)
        r.fetchLimit = 1
        return try? context.fetch(r).first
    }

    // MARK: Writes

    @discardableResult
    func save(_ facts: BottleFacts) -> UUID {
        var f = facts.sanitized()
        f.updatedAt = Date()
        let obj = bottle(f.id) ?? ShelfBottle(entity: entity("ShelfBottle"), insertInto: context)
        obj.apply(f)
        commit()
        return f.id
    }

    func update(_ id: UUID, _ change: (BottleFacts) -> BottleFacts) {
        guard let obj = bottle(id) else { return }
        obj.apply(change(obj.facts).sanitized())
        commit()
    }

    func addBackup(of id: UUID) {
        guard let src = bottle(id)?.facts else { return }
        var copy = BottleFacts(name: src.name, distillery: src.distillery, type: src.type, proof: src.proof,
                               ageYears: src.ageYears, sizeML: src.sizeML, liquidHex: src.liquidHex)
        copy.createdAt = Date()
        save(copy)
    }

    func delete(_ obj: NSManagedObject) {
        context.delete(obj)
        commit()
    }

    func save(_ wish: WishFacts) {
        let w = wish.sanitized()
        let r = NSFetchRequest<WishItem>(entityName: "WishItem")
        r.predicate = NSPredicate(format: "uuid == %@", w.id as CVarArg)
        r.fetchLimit = 1
        let obj = (try? context.fetch(r).first) ?? WishItem(entity: entity("WishItem"), insertInto: context)
        obj.apply(w)
        commit()
    }

    /// "Found it!": moves a wishlist entry onto the shelf as a sealed bottle.
    @discardableResult
    func found(_ wish: WishItem) -> UUID {
        let w = wish.facts
        var b = BottleFacts(name: w.name, distillery: w.distillery, type: w.type)
        b.notes = w.notes
        b.createdAt = Date()
        context.delete(wish)
        return save(b)
    }

    // MARK: Files

    func exportData() throws -> Data {
        let file = ShelfFile(bottles: allBottles().map(\.facts), wishlist: allWishes().map(\.facts))
        return try ShelfFile.encode(file)
    }

    /// Merges a shelf file: entries with a known id are replaced, new ones added.
    /// Nothing on this phone is deleted. Returns how many bottles came in.
    @discardableResult
    func importData(_ data: Data) throws -> Int {
        let file = try ShelfFile.decode(data)
        let room = max(0, ShelfRules.bottleLimit - allBottles().count)
        var added = 0
        for b in file.bottles {
            if let existing = bottle(b.id) {
                existing.apply(b)
            } else if added < room {
                ShelfBottle(entity: entity("ShelfBottle"), insertInto: context).apply(b)
                added += 1
            }
        }
        let wishIDs = Set(allWishes().compactMap(\.uuid))
        for w in file.wishlist where !wishIDs.contains(w.id) {
            WishItem(entity: entity("WishItem"), insertInto: context).apply(w)
        }
        commit()
        return file.bottles.count
    }

    func deleteEverything() {
        for b in allBottles() { context.delete(b) }
        for w in allWishes() { context.delete(w) }
        commit()
    }

    private func entity(_ name: String) -> NSEntityDescription {
        ShelfModel.model.entitiesByName[name]!
    }

    private func commit() {
        guard context.hasChanges else { return }
        do { try context.save() } catch { context.rollback() }
    }
}
