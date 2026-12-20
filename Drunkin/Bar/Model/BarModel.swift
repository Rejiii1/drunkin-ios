import CoreData
import Foundation

// The home bar, mirrored to the user's private iCloud by
// NSPersistentCloudKitContainer. CloudKit rules: every attribute optional or
// defaulted, no unique constraints, no relationships (records point at each
// other by id string, like the web app's export). Adding attributes or
// entities later is fine; renaming or removing one breaks sync.
// Keep schema/cloudkit.ckdb and BarTests.testModelMatchesCloudKitSchemaFile in step.

/// A user-added or edited catalog entry (company, brand, expression,
/// collection), stored as JSON. Wins over the bundled entry with the same key.
@objc(BarCatalogEdit)
final class BarCatalogEdit: NSManagedObject {
    @NSManaged var kind: String?
    @NSManaged var key: String?
    @NSManaged var json: String?
    @NSManaged var removed: Bool
    @NSManaged var updatedAt: Date?
}

/// A physical bottle of an expression.
@objc(BarBottle)
final class BarBottle: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var legacyID: Int64
    @NSManaged var expressionID: String?
    @NSManaged var status: String?
    @NSManaged var fill: Double
    @NSManaged var sizeML: Int64
    @NSManaged var purchasedAt: Date?
    @NSManaged var price: Double
    @NSManaged var store: String?
    @NSManaged var openedAt: Date?
    @NSManaged var killedAt: Date?
    @NSManaged var pick: String?
    @NSManaged var barrel: String?
    @NSManaged var notes: String?
    @NSManaged var isDefault: Bool
    @NSManaged var exitKind: String?
    @NSManaged var exitNote: String?
    @NSManaged var exitPrice: Double
    @NSManaged var photo: Data?
    @NSManaged var createdAt: Date?
    @NSManaged var updatedAt: Date?
    @NSManaged var batch: String?
    @NSManaged var proof: NSNumber?
    @NSManaged var age: NSNumber?
}

/// One tasting-log entry: a pour from a bottle, with an optional rating and notes.
@objc(BarPour)
final class BarPour: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var legacyID: Int64
    @NSManaged var bottleID: String?
    @NSManaged var expressionID: String?
    @NSManaged var pouredAt: Date?
    @NSManaged var oz: Double
    @NSManaged var style: String?
    @NSManaged var rating: Double
    @NSManaged var notes: String?
    @NSManaged var tags: String?
    @NSManaged var flightID: String?
    @NSManaged var cocktail: String?
    @NSManaged var away: Bool
    @NSManaged var place: String?
    @NSManaged var personID: String?
    @NSManaged var mixID: String?
}

@objc(BarPerson)
final class BarPerson: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var legacyID: Int64
    @NSManaged var name: String?
    @NSManaged var hidden: Bool
}

@objc(BarWish)
final class BarWish: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var legacyID: Int64
    @NSManaged var expressionID: String?
    @NSManaged var name: String?
    @NSManaged var brandName: String?
    @NSManaged var priority: String?
    @NSManaged var targetPrice: Double
    @NSManaged var seenPrice: Double
    @NSManaged var notes: String?
    @NSManaged var sightings: String?
    @NSManaged var foundAt: Date?
    @NSManaged var createdAt: Date?
}

/// A flight (themed, blind or a tasting night), stored as JSON.
@objc(BarFlight)
final class BarFlight: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var legacyID: Int64
    @NSManaged var json: String?
    @NSManaged var createdAt: Date?
}

/// What went into an infinity bottle.
@objc(BarBlendPart)
final class BarBlendPart: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var bottleID: String?
    @NSManaged var expressionID: String?
    @NSManaged var ml: Double
    @NSManaged var at: Date?
}

@objc(BarSetting)
final class BarSetting: NSManagedObject {
    @NSManaged var key: String?
    @NSManaged var json: String?
    @NSManaged var updatedAt: Date?
}

enum BarModel {
    /// Built in code (no .xcdatamodeld to keep in sync with XcodeGen). One
    /// shared instance, so every container in the process uses the same entities.
    static let model: NSManagedObjectModel = {
        func attr(_ name: String, _ type: NSAttributeType, default value: Any? = nil, external: Bool = false) -> NSAttributeDescription {
            let a = NSAttributeDescription()
            a.name = name
            a.attributeType = type
            a.isOptional = true
            a.defaultValue = value
            a.allowsExternalBinaryDataStorage = external
            return a
        }
        func s(_ n: String) -> NSAttributeDescription { attr(n, .stringAttributeType, default: "") }
        func d(_ n: String) -> NSAttributeDescription { attr(n, .dateAttributeType) }
        func dbl(_ n: String, _ v: Double = 0) -> NSAttributeDescription { attr(n, .doubleAttributeType, default: v) }
        func int(_ n: String, _ v: Int64 = 0) -> NSAttributeDescription { attr(n, .integer64AttributeType, default: v) }
        func bool(_ n: String) -> NSAttributeDescription { attr(n, .booleanAttributeType, default: false) }
        func uuid() -> NSAttributeDescription { attr("uuid", .UUIDAttributeType) }
        func entity(_ name: String, _ cls: AnyClass, _ attrs: [NSAttributeDescription]) -> NSEntityDescription {
            let e = NSEntityDescription()
            e.name = name
            e.managedObjectClassName = NSStringFromClass(cls)
            e.properties = attrs
            return e
        }

        let m = NSManagedObjectModel()
        m.entities = [
            entity("BarCatalogEdit", BarCatalogEdit.self, [s("kind"), s("key"), s("json"), bool("removed"), d("updatedAt")]),
            entity("BarBottle", BarBottle.self, [
                uuid(), int("legacyID"), s("expressionID"), attr("status", .stringAttributeType, default: "sealed"),
                dbl("fill", 1), int("sizeML", 750), d("purchasedAt"), dbl("price"), s("store"), d("openedAt"),
                d("killedAt"), s("pick"), s("barrel"), s("notes"), bool("isDefault"), s("exitKind"), s("exitNote"),
                dbl("exitPrice"), attr("photo", .binaryDataAttributeType, external: true), d("createdAt"), d("updatedAt"),
                s("batch"), attr("proof", .doubleAttributeType), attr("age", .doubleAttributeType),
            ]),
            entity("BarPour", BarPour.self, [
                uuid(), int("legacyID"), s("bottleID"), s("expressionID"), d("pouredAt"), dbl("oz", 1.5),
                attr("style", .stringAttributeType, default: "neat"), dbl("rating"), s("notes"), s("tags"), s("flightID"),
                s("cocktail"), bool("away"), s("place"), s("personID"), s("mixID"),
            ]),
            entity("BarPerson", BarPerson.self, [uuid(), int("legacyID"), s("name"), bool("hidden")]),
            entity("BarWish", BarWish.self, [
                uuid(), int("legacyID"), s("expressionID"), s("name"), s("brandName"),
                attr("priority", .stringAttributeType, default: "want"), dbl("targetPrice"), dbl("seenPrice"),
                s("notes"), s("sightings"), d("foundAt"), d("createdAt"),
            ]),
            entity("BarFlight", BarFlight.self, [uuid(), int("legacyID"), s("json"), d("createdAt")]),
            entity("BarBlendPart", BarBlendPart.self, [uuid(), s("bottleID"), s("expressionID"), dbl("ml"), d("at")]),
            entity("BarSetting", BarSetting.self, [s("key"), s("json"), d("updatedAt")]),
        ]
        return m
    }()

    static func entity(_ name: String) -> NSEntityDescription { model.entitiesByName[name]! }
}
