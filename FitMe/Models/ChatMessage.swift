import FitEngine
import Foundation
import os
import SwiftData

/// Who wrote a chat message.
enum ChatAuthor: String, Sendable {
    case user
    case stylist
}

/// An outfit the stylist showed, as it was then: the pieces by id and by the names they had (the closet may change
/// since), the occasion and the line of why.
struct StoredChatOutfit: Codable, Hashable, Sendable {
    var itemIDs: [String]
    var names: [String]
    /// Raw `Occasion` value.
    var occasion: String
    var why: String

    init(itemIDs: [String], names: [String], occasion: String, why: String) {
        self.itemIDs = itemIDs
        self.names = names
        self.occasion = occasion
        self.why = why
    }

    init(_ outfit: ChatOutfit) {
        self.init(
            itemIDs: outfit.outfit.allItems.map(\.id),
            names: outfit.outfit.allItems.map(\.name),
            occasion: outfit.occasion.rawValue,
            why: outfit.why
        )
    }

    /// Outfits saved by another version may lack a field.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemIDs = try c.decodeIfPresent([String].self, forKey: .itemIDs) ?? []
        names = try c.decodeIfPresent([String].self, forKey: .names) ?? []
        occasion = try c.decodeIfPresent(String.self, forKey: .occasion) ?? Occasion.casual.rawValue
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
    }

    var occasionValue: Occasion? {
        Occasion(rawValue: occasion)
    }
}

/// One message in the stylist chat: the user's (text, maybe a photo) or the stylist's (text, maybe outfits). Kept
/// only on the phone; "New chat" deletes them all.
@Model
final class ChatMessage {
    var messageID: UUID
    /// Its place in the conversation: messages sort by it.
    var order: Int
    var createdAt: Date
    /// Raw `ChatAuthor` value; a string so it can be filtered on (SwiftData can't predicate on enums).
    var authorRaw: String
    var text: String
    /// The first photo the user attached (JPEG, prepared by `ChatPhoto`). Stored outside the database file. A
    /// message from before several photos could be sent has only this one.
    @Attribute(.externalStorage) var photo: Data?
    /// The photos after the first, in the order attached: `[Data]` as a binary property list; nil with one photo or
    /// none, so a message with one photo is stored as it always was.
    @Attribute(.externalStorage) private var morePhotosData: Data?
    /// On the user's message with photos: the stylist's line on the clothes in them, one clause per photo when
    /// there are several, which stands in for the photos in later turns, so they are sent only once.
    var photoDescription: String?
    /// `[StoredChatOutfit]` as JSON; nil when the stylist showed none.
    private var outfitsData: Data?

    init(order: Int, author: ChatAuthor, text: String, photos: [Data] = [], createdAt: Date = .now) {
        messageID = UUID()
        self.order = order
        authorRaw = author.rawValue
        self.text = text
        photo = photos.first
        morePhotosData = Self.encoded(Array(photos.dropFirst()))
        self.createdAt = createdAt
    }

    var author: ChatAuthor {
        ChatAuthor(rawValue: authorRaw) ?? .user
    }

    /// Every photo attached, in the order attached.
    var photos: [Data] {
        guard let photo else { return [] }
        guard let morePhotosData else { return [photo] }
        do {
            return try [photo] + PropertyListDecoder().decode([Data].self, from: morePhotosData)
        } catch {
            // Written by this type only, so this isn't expected; the first photo is still there to show and send.
            Logger.chat.error("Couldn't read a message's other photos: \(String(describing: error))")
            return [photo]
        }
    }

    private static func encoded(_ photos: [Data]) -> Data? {
        guard !photos.isEmpty else { return nil }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do {
            return try encoder.encode(photos)
        } catch {
            // An array of Data always encodes as a property list; logged rather than dropped silently all the same.
            Logger.chat.error("Couldn't store a message's other photos: \(String(describing: error))")
            return nil
        }
    }

    var outfits: [StoredChatOutfit] {
        get { outfitsData.flatMap { try? JSONDecoder().decode([StoredChatOutfit].self, from: $0) } ?? [] }
        set { outfitsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }
}
