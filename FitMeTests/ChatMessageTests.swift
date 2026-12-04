import Foundation
import Testing
@testable import FitMe

struct ChatMessageTests {
    @Test func theOutfitsShownAreKept() {
        let outfits = [
            StoredChatOutfit(itemIDs: ["a", "b"], names: ["Tee", "Jeans"], occasion: "casual", why: "Easy."),
            StoredChatOutfit(itemIDs: ["c"], names: ["Dress"], occasion: "date", why: "Bold."),
        ]
        let message = ChatMessage(order: 1, author: .stylist, text: "Try these.")
        #expect(message.outfits.isEmpty)

        message.outfits = outfits

        #expect(message.outfits == outfits)
        #expect(message.author == .stylist)
        #expect(message.outfits.map(\.occasionValue) == [.casual, .date])
    }

    /// An outfit saved by a version that kept less still reads, with what it lacks left empty.
    @Test func anOutfitWithAFieldMissingStillReads() throws {
        let json = Data(#"[{"itemIDs":["a"],"names":["Tee"],"occasion":"work"}]"#.utf8)
        let outfits = try JSONDecoder().decode([StoredChatOutfit].self, from: json)
        #expect(outfits == [StoredChatOutfit(itemIDs: ["a"], names: ["Tee"], occasion: "work", why: "")])
    }
}
