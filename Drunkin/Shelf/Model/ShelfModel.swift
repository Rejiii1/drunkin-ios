import CoreData
import Foundation

// The home-bar shelf. Core Data mirrored to the user's own iCloud by
// NSPersistentCloudKitContainer. CloudKit rules: every attribute optional or
// defaulted, no unique constraints, no required relationships. Adding
// attributes or entities later is fine; renaming or removing one breaks sync.
// Keep schema/cloudkit.ckdb in step with this file.
//
// App Review 1.4.3: the shelf tracks how full a bottle is, never how much
// anyone drank. No pour counters, streaks or consumption stats.

enum SpiritType: String, CaseIterable, Codable, Identifiable {
    case bourbon, rye, wheated, americanWhiskey, scotch, irish, japanese, worldWhiskey
    case rum, tequila, mezcal, gin, vodka, brandy, liqueur, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bourbon: "Bourbon"
        case .rye: "Rye"
        case .wheated: "Wheated bourbon"
        case .americanWhiskey: "American whiskey"
        case .scotch: "Scotch"
        case .irish: "Irish whiskey"
        case .japanese: "Japanese whisky"
        case .worldWhiskey: "World whisky"
        case .rum: "Rum"
        case .tequila: "Tequila"
        case .mezcal: "Mezcal"
        case .gin: "Gin"
        case .vodka: "Vodka"
        case .brandy: "Brandy"
        case .liqueur: "Liqueur"
        case .other: "Other"
        }
    }

    /// Default liquid color for the bottle drawing, as 0xRRGGBB.
    var liquid: UInt32 {
        switch self {
        case .bourbon, .wheated, .americanWhiskey: 0xB5651D
        case .rye: 0xA0522D
        case .scotch, .irish, .japanese, .worldWhiskey: 0xC98A2B
        case .rum, .brandy: 0x8B4513
        case .tequila, .mezcal: 0xE8D9A8
        case .gin, .vodka: 0xDCE9F2
        case .liqueur: 0x7B2D26
        case .other: 0xC9A66B
        }
    }
}

enum BottleStatus: String, CaseIterable, Codable {
    case sealed, open, finished

    var label: String {
        switch self {
        case .sealed: "Sealed"
        case .open: "Open"
        case .finished: "Finished"
        }
    }
}

enum WishPriority: String, CaseIterable, Codable, Identifiable {
    case unicorn, want, maybe
    var id: String { rawValue }

    var label: String {
        switch self {
        case .unicorn: "Unicorn"
        case .want: "Want"
        case .maybe: "Maybe"
        }
    }

    var rank: Int {
        switch self {
        case .unicorn: 0
        case .want: 1
        case .maybe: 2
        }
    }
}

@objc(ShelfBottle)
final class ShelfBottle: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var name: String?
    @NSManaged var distillery: String?
    @NSManaged var typeRaw: String?
    @NSManaged var proof: Double
    @NSManaged var ageYears: Double
    @NSManaged var sizeML: Int64
    @NSManaged var fill: Double
    @NSManaged var statusRaw: String?
    @NSManaged var rating: Int64
    @NSManaged var price: Double
    @NSManaged var store: String?
    @NSManaged var notes: String?
    @NSManaged var liquidHex: String?
    @NSManaged var createdAt: Date?
    @NSManaged var openedAt: Date?
    @NSManaged var finishedAt: Date?
    @NSManaged var updatedAt: Date?

    var facts: BottleFacts {
        BottleFacts(
            id: uuid ?? UUID(),
            name: name ?? "",
            distillery: distillery ?? "",
            type: SpiritType(rawValue: typeRaw ?? "") ?? .other,
            proof: proof > 0 ? proof : nil,
            ageYears: ageYears > 0 ? ageYears : nil,
            sizeML: Int(sizeML),
            fill: fill,
            status: BottleStatus(rawValue: statusRaw ?? "") ?? .sealed,
            rating: rating > 0 ? Int(rating) : nil,
            price: price > 0 ? price : nil,
            store: store ?? "",
            notes: notes ?? "",
            liquidHex: liquidHex ?? "",
            createdAt: createdAt,
            openedAt: openedAt,
            finishedAt: finishedAt,
            updatedAt: updatedAt
        )
    }

    func apply(_ f: BottleFacts) {
        if uuid == nil { uuid = f.id }
        name = f.name
        distillery = f.distillery
        typeRaw = f.type.rawValue
        proof = f.proof ?? 0
        ageYears = f.ageYears ?? 0
        sizeML = Int64(f.sizeML)
        fill = f.fill
        statusRaw = f.status.rawValue
        rating = Int64(f.rating ?? 0)
        price = f.price ?? 0
        store = f.store
        notes = f.notes
        liquidHex = f.liquidHex
        createdAt = f.createdAt ?? createdAt ?? Date()
        openedAt = f.openedAt
        finishedAt = f.finishedAt
        updatedAt = f.updatedAt ?? Date()
    }
}

@objc(WishItem)
final class WishItem: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var name: String?
    @NSManaged var distillery: String?
    @NSManaged var typeRaw: String?
    @NSManaged var priorityRaw: String?
    @NSManaged var notes: String?
    @NSManaged var createdAt: Date?

    var facts: WishFacts {
        WishFacts(
            id: uuid ?? UUID(),
            name: name ?? "",
            distillery: distillery ?? "",
            type: SpiritType(rawValue: typeRaw ?? "") ?? .other,
            priority: WishPriority(rawValue: priorityRaw ?? "") ?? .want,
            notes: notes ?? "",
            createdAt: createdAt
        )
    }

    func apply(_ f: WishFacts) {
        if uuid == nil { uuid = f.id }
        name = f.name
        distillery = f.distillery
        typeRaw = f.type.rawValue
        priorityRaw = f.priority.rawValue
        notes = f.notes
        createdAt = f.createdAt ?? createdAt ?? Date()
    }
}

enum ShelfModel {
    /// Built in code (no .xcdatamodeld to keep in sync with XcodeGen). One shared
    /// instance, so every container in the process uses the same entities.
    static let model: NSManagedObjectModel = {
        func attr(_ name: String, _ type: NSAttributeType, default value: Any? = nil) -> NSAttributeDescription {
            let a = NSAttributeDescription()
            a.name = name
            a.attributeType = type
            a.isOptional = true
            a.defaultValue = value
            return a
        }
        func entity(_ name: String, _ cls: AnyClass, _ attrs: [NSAttributeDescription]) -> NSEntityDescription {
            let e = NSEntityDescription()
            e.name = name
            e.managedObjectClassName = NSStringFromClass(cls)
            e.properties = attrs
            return e
        }

        let bottle = entity("ShelfBottle", ShelfBottle.self, [
            attr("uuid", .UUIDAttributeType),
            attr("name", .stringAttributeType, default: ""),
            attr("distillery", .stringAttributeType, default: ""),
            attr("typeRaw", .stringAttributeType, default: SpiritType.bourbon.rawValue),
            attr("proof", .doubleAttributeType, default: 0.0),
            attr("ageYears", .doubleAttributeType, default: 0.0),
            attr("sizeML", .integer64AttributeType, default: 750),
            attr("fill", .doubleAttributeType, default: 1.0),
            attr("statusRaw", .stringAttributeType, default: BottleStatus.sealed.rawValue),
            attr("rating", .integer64AttributeType, default: 0),
            attr("price", .doubleAttributeType, default: 0.0),
            attr("store", .stringAttributeType, default: ""),
            attr("notes", .stringAttributeType, default: ""),
            attr("liquidHex", .stringAttributeType, default: ""),
            attr("createdAt", .dateAttributeType),
            attr("openedAt", .dateAttributeType),
            attr("finishedAt", .dateAttributeType),
            attr("updatedAt", .dateAttributeType),
        ])
        let wish = entity("WishItem", WishItem.self, [
            attr("uuid", .UUIDAttributeType),
            attr("name", .stringAttributeType, default: ""),
            attr("distillery", .stringAttributeType, default: ""),
            attr("typeRaw", .stringAttributeType, default: SpiritType.bourbon.rawValue),
            attr("priorityRaw", .stringAttributeType, default: WishPriority.want.rawValue),
            attr("notes", .stringAttributeType, default: ""),
            attr("createdAt", .dateAttributeType),
        ])

        let m = NSManagedObjectModel()
        m.entities = [bottle, wish]
        return m
    }()
}
