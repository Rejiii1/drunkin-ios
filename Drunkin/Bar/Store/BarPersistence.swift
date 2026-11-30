import CloudKit
import CoreData
import Foundation

/// Owns the bar's Core Data stack. With iCloud signed in, the store is
/// mirrored to the user's private CloudKit database by
/// NSPersistentCloudKitContainer, so the bar follows them to every device.
/// Without iCloud it's a local store at the same path, so signing in later
/// starts syncing what's there.
final class BarPersistence {
    enum Mode: Equatable { case iCloud, localOnly, inMemory }

    let container: NSPersistentContainer
    let mode: Mode

    var context: NSManagedObjectContext { container.viewContext }

    static let shared = BarPersistence()

    init(inMemory: Bool = false) {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let id = Bundle.main.object(forInfoDictionaryKey: "CloudKitContainerIdentifier") as? String
        let validID = (id?.isEmpty == false && id?.contains("$(") == false) ? id : nil

        if inMemory || isTesting {
            container = BarPersistence.memoryContainer()
            mode = .inMemory
            return
        }

        let url = BarPersistence.storeURL()
        if let validID, FileManager.default.ubiquityIdentityToken != nil {
            let c = NSPersistentCloudKitContainer(name: "Bar", managedObjectModel: BarModel.model)
            let d = BarPersistence.description(url)
            let options = NSPersistentCloudKitContainerOptions(containerIdentifier: validID)
            options.databaseScope = .private
            d.cloudKitContainerOptions = options
            c.persistentStoreDescriptions = [d]
            var failed = false
            c.loadPersistentStores { _, error in if error != nil { failed = true } }
            if !failed {
                container = c
                mode = .iCloud
                BarPersistence.configure(c.viewContext)
                return
            }
        }

        let c = NSPersistentContainer(name: "Bar", managedObjectModel: BarModel.model)
        c.persistentStoreDescriptions = [BarPersistence.description(url)]
        var failed = false
        c.loadPersistentStores { _, error in if error != nil { failed = true } }
        if failed {
            container = BarPersistence.memoryContainer()
            mode = .inMemory
        } else {
            container = c
            mode = .localOnly
            BarPersistence.configure(c.viewContext)
        }
    }

    private static func memoryContainer() -> NSPersistentContainer {
        let c = NSPersistentContainer(name: "Bar", managedObjectModel: BarModel.model)
        let d = NSPersistentStoreDescription()
        d.type = NSInMemoryStoreType
        c.persistentStoreDescriptions = [d]
        c.loadPersistentStores { _, _ in }
        configure(c.viewContext)
        return c
    }

    private static func storeURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Bar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("bar.sqlite")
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
