import FitEngine
import Foundation
import SwiftData

/// A closet item as stored on device. The styling engine never sees this type; it works on `Item` values.
@Model
final class ItemRecord: StudioPhotoHolding {
    @Attribute(.unique) var itemID: String
    var name: String
    var category: ItemCategory
    var subcategory: String?
    var colors: [StoredColor]
    var pattern: ItemPattern
    var formality: Int
    var warmth: Int
    var fit: Fit
    var isStatement: Bool
    var styleTags: [StyleTag]
    var waterResistant: Bool
    /// Nil for items tagged before fabric was recorded.
    var fabric: Fabric?
    /// The metal a watch or a piece of jewelry shows. Nil when it isn't known, as for items from before it was
    /// recorded.
    var metal: MetalTone?
    var isAvailable: Bool
    var wearCount: Int
    var lastWorn: Date?
    var addedAt: Date

    /// Original photo (JPEG) and the item cut out on a transparent square (PNG). Stored outside the database file.
    @Attribute(.externalStorage) var photo: Data?
    /// The cutout shown: the phone's, or the studio photo (see `StudioPhotoHolding`). Pieces from before studio
    /// photos have only this.
    @Attribute(.externalStorage) var cutout: Data?
    @Attribute(.externalStorage) var originalCutout: Data?
    @Attribute(.externalStorage) var studioCutout: Data?
    @Attribute(.externalStorage) var studioSource: Data?
    var studioSourceIsCrop: Bool?
    var studioNeckline: String?
    var studioState: StudioState?
    var studioFailure: String?
    var studioResent: Bool?
    /// `StudioAttempt` as JSON text (see `StudioPhotoHolding.attempt`).
    var studioAttempt: String?
    /// The colors the phone measured, kept once a studio photo's replace them (`StudioPhotoHolding.phoneColors`).
    var phoneColors: [StoredColor]?
    /// SHA-256 of the photo this item was created from, so adding the same photo again is skipped.
    var sourceFingerprint: String?
    /// Set when the item was matched to its product page online.
    var brand: String?
    var productURL: URL?

    init(item: Item, photo: Data? = nil, cutout: Data? = nil, addedAt: Date = .now) {
        itemID = item.id
        name = item.name
        category = item.category
        subcategory = item.subcategory
        colors = item.colors.map(StoredColor.init)
        pattern = item.pattern
        formality = item.formality
        warmth = item.warmth
        fit = item.fit
        isStatement = item.isStatement
        styleTags = item.styleTags.sorted { $0.rawValue < $1.rawValue }
        waterResistant = item.waterResistant
        fabric = item.fabric
        metal = item.metal
        isAvailable = item.isAvailable
        wearCount = item.wearCount
        lastWorn = item.lastWorn
        self.photo = photo
        self.cutout = cutout
        self.addedAt = addedAt
    }

    /// Copies everything the user can edit. Identity, photos and wear history stay as they are.
    func update(from item: Item) {
        name = item.name
        category = item.category
        subcategory = item.subcategory
        colors = item.colors.map(StoredColor.init)
        pattern = item.pattern
        formality = item.formality
        warmth = item.warmth
        fit = item.fit
        isStatement = item.isStatement
        styleTags = item.styleTags.sorted { $0.rawValue < $1.rawValue }
        waterResistant = item.waterResistant
        fabric = item.fabric
        metal = item.metal
        isAvailable = item.isAvailable
    }

    /// An editor's copy written back: the owner's edits, with the colors as they are now. No editor changes colors,
    /// and a studio photo that landed while the editor was open replaced them after the copy was made.
    func applyEdits(_ item: Item) {
        var edited = item
        edited.colors = self.item.colors
        update(from: edited)
    }

    var isJudgedByMetal: Bool {
        item.isJudgedByMetal
    }

    /// Everything a product photo replaces, so it can be put back.
    struct Snapshot {
        let item: Item
        let photo: Data?
        let studio: StudioPhotos
        let brand: String?
        let productURL: URL?
    }

    var snapshot: Snapshot {
        Snapshot(item: item, photo: photo, studio: studioPhotos, brand: brand, productURL: productURL)
    }

    func restore(_ snapshot: Snapshot) {
        update(from: snapshot.item)
        photo = snapshot.photo
        takeStudio(from: snapshot.studio)
        brand = snapshot.brand
        productURL = snapshot.productURL
    }

    var item: Item {
        Item(
            id: itemID,
            name: name,
            category: category,
            subcategory: subcategory,
            colors: colors.map { ItemColor(hex: $0.hex, proportion: $0.proportion) },
            pattern: pattern,
            formality: formality,
            warmth: warmth,
            fit: fit,
            isStatement: isStatement,
            styleTags: Set(styleTags),
            waterResistant: waterResistant,
            fabric: fabric,
            metal: metal,
            isAvailable: isAvailable,
            wearCount: wearCount,
            lastWorn: lastWorn
        )
    }
}

/// `ItemColor` minus its derived color-space values, which are recomputed from the hex on load.
struct StoredColor: Codable, Hashable {
    var hex: String
    var proportion: Double

    init(_ color: ItemColor) {
        hex = color.hex
        proportion = color.proportion
    }
}
