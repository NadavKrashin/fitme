import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// The models as they were stored before watches and jewelry: no `metal` on an item or in a draft's tags. Kept under
/// the same type names, which is what a store goes by.
private enum BeforeMetal {
    @Model
    final class ItemRecord {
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
        var fabric: Fabric?
        var isAvailable: Bool
        var wearCount: Int
        var lastWorn: Date?
        var addedAt: Date
        @Attribute(.externalStorage) var photo: Data?
        @Attribute(.externalStorage) var cutout: Data?
        var sourceFingerprint: String?
        var brand: String?
        var productURL: URL?

        init(itemID: String, name: String, category: ItemCategory, colors: [StoredColor], fabric: Fabric?) {
            self.itemID = itemID
            self.name = name
            self.category = category
            self.colors = colors
            pattern = .solid
            formality = 3
            warmth = 1
            fit = .regular
            isStatement = false
            styleTags = [.classic]
            waterResistant = false
            self.fabric = fabric
            isAvailable = true
            wearCount = 4
            addedAt = Date(timeIntervalSince1970: 1_790_000_000)
        }
    }

    struct ItemTags: Codable, Hashable {
        var name: String
        var category: ItemCategory
        var subcategory: String
        var pattern: ItemPattern
        var formality: Int
        var warmth: Int
        var fit: Fit
        var isStatement: Bool
        var styleTags: [StyleTag]
        var waterResistant: Bool
        var fabric: Fabric?
    }

    @Model
    final class CaptureDraft {
        @Attribute(.unique) var draftID: String
        var status: FitMe.CaptureDraft.Status
        var errorMessage: String?
        var createdAt: Date
        @Attribute(.externalStorage) var originalImage: Data
        @Attribute(.externalStorage) var photo: Data?
        @Attribute(.externalStorage) var cutout: Data?
        var colors: [StoredColor]
        var tags: ItemTags?
        var fingerprint: String?
        var brand: String?
        var productURL: URL?

        init(draftID: String, tags: ItemTags) {
            self.draftID = draftID
            status = .ready
            createdAt = Date(timeIntervalSince1970: 1_790_000_000)
            originalImage = Data([1, 2, 3])
            colors = []
            self.tags = tags
        }
    }
}

/// A closet saved by an earlier version must open, with everything in it, after an update that adds a field.
@MainActor
struct StoreUpgradeTests {
    @Test func aClosetFromBeforeMetalOpensWithItsItemsAndDrafts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FitMe-upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "FitMe.store")

        try saveAsBeforeMetal(to: store)
        try readWhatWasThereAndSetMetal(in: store)

        // A later launch reads what that one wrote, from the file and not from a context that still holds it.
        let container = try Self.open(store)
        #expect(try container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first?.item.metal == .silver)
        #expect(try container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first?.category == .watch)
        #expect(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first?.tags?.metal == .gold)
        #expect(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first?.tags?.name == "Gold ring")
    }

    /// A store from before the stylist chat opens, keeps a message with a photo, and reads it back next time.
    @Test func aStoreFromBeforeTheChatKeepsAMessage() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FitMe-upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "FitMe.store")
        let photo = Data("a photo of me".utf8)

        try saveAsBeforeTheChat(to: store)
        try writeAMessage(with: photo, in: store)

        let container = try Self.open(store)
        let message = try #require(try container.mainContext.fetch(FetchDescriptor<ChatMessage>()).first)
        #expect(message.text == "How's this?")
        #expect(message.author == .user)
        #expect(message.photo == photo)
        #expect(try container.mainContext.fetch(FetchDescriptor<WearEntry>()).count == 1)
    }

    /// Everything but the chat, as stored before it: the other models haven't changed since.
    private func saveAsBeforeTheChat(to store: URL) throws {
        let old = try ModelContainer(
            for: Schema(Persistence.models.filter { $0 != ChatMessage.self }),
            configurations: ModelConfiguration(url: store)
        )
        old.mainContext.insert(WearEntry(
            outfit: Outfit(items: []), occasion: .casual, wornOn: .now, previousLastWorn: [:]
        ))
        try old.mainContext.save()
    }

    private func writeAMessage(with photo: Data, in store: URL) throws {
        let container = try Self.open(store)
        #expect(try container.mainContext.fetch(FetchDescriptor<WearEntry>()).count == 1)
        container.mainContext.insert(ChatMessage(order: 0, author: .user, text: "How's this?", photo: photo))
        try container.mainContext.save()
    }

    private static func open(_ store: URL) throws -> ModelContainer {
        try ModelContainer(for: Schema(Persistence.models), configurations: ModelConfiguration(url: store))
    }

    /// The first launch after the update, in its own scope so its container is closed afterwards.
    private func readWhatWasThereAndSetMetal(in store: URL) throws {
        let container = try Self.open(store)
        let items = try container.mainContext.fetch(FetchDescriptor<ItemRecord>())
        let watch = try #require(items.first)
        #expect(items.count == 1)
        #expect(watch.name == "Steel watch")
        #expect(watch.category == .accessory)
        #expect(watch.fabric == .leather)
        #expect(watch.wearCount == 4)
        #expect(watch.colors.map(\.hex) == ["#B4B8BE"])
        #expect(watch.metal == nil)
        #expect(watch.item.metal == nil)

        let draft = try #require(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first)
        #expect(draft.status == .ready)
        #expect(draft.tags?.name == "Gold ring")
        #expect(draft.tags?.fabric == .other)
        #expect(draft.tags?.metal == nil)

        // And the new field can be written to what was there.
        watch.category = .watch
        watch.metal = .silver
        draft.tags?.metal = .gold
        try container.mainContext.save()
    }

    /// In its own scope so the old container is closed before the store is opened with today's models.
    private func saveAsBeforeMetal(to store: URL) throws {
        let old = try ModelContainer(
            for: Schema([BeforeMetal.ItemRecord.self, BeforeMetal.CaptureDraft.self]),
            configurations: ModelConfiguration(url: store)
        )
        old.mainContext.insert(BeforeMetal.ItemRecord(
            itemID: "w1",
            name: "Steel watch",
            category: .accessory,
            colors: [StoredColor(ItemColor(hex: "#B4B8BE"))],
            fabric: .leather
        ))
        old.mainContext.insert(BeforeMetal.CaptureDraft(draftID: "d1", tags: BeforeMetal.ItemTags(
            name: "Gold ring",
            category: .accessory,
            subcategory: "ring",
            pattern: .solid,
            formality: 3,
            warmth: 1,
            fit: .regular,
            isStatement: false,
            styleTags: [],
            waterResistant: false,
            fabric: .other
        )))
        try old.mainContext.save()
    }
}
