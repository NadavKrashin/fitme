import FitEngine
import Foundation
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
    /// The photo the user attached (JPEG, prepared by `ChatPhoto`). Stored outside the database file.
    @Attribute(.externalStorage) var photo: Data?
    /// On the user's message with a photo: the stylist's one line on the clothes in it, which stands in for the
    /// photo in later turns, so it is sent only once.
    var photoDescription: String?
    /// `[StoredChatOutfit]` as JSON; nil when the stylist showed none.
    private var outfitsData: Data?

    init(order: Int, author: ChatAuthor, text: String, photo: Data? = nil, createdAt: Date = .now) {
        messageID = UUID()
        self.order = order
        authorRaw = author.rawValue
        self.text = text
        self.photo = photo
        self.createdAt = createdAt
    }

    var author: ChatAuthor {
        ChatAuthor(rawValue: authorRaw) ?? .user
    }

    var outfits: [StoredChatOutfit] {
        get { outfitsData.flatMap { try? JSONDecoder().decode([StoredChatOutfit].self, from: $0) } ?? [] }
        set { outfitsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }
}
