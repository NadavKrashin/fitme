import FitEngine
import Foundation
import Testing
@testable import FitMe

/// The screenshots' canned chat: real demo pieces, in outfits that hold together.
struct ScreenshotStylistChatTests {
    private func brief() throws -> ChatBrief {
        try ChatBrief(
            closet: DemoCloset.items(), preferences: StylePreferences(), temperatureFeel: .average, weather: nil,
            today: .now
        )
    }

    @Test func itsOutfitsAreDemoPiecesThatHoldTogether() async throws {
        let chat = ScreenshotStylistChat()

        let asked = try await chat.reply(to: "Dinner?", photo: nil, history: [], brief: brief())
        let photo = try await chat.reply(to: "", photo: Data([1]), history: [], brief: brief())

        // Every id is in the demo closet, and none was left out of its outfit.
        #expect(asked.outfits.map(\.outfit.allItems.count) == ScreenshotStylistChat.outfits.map(\.ids.count))
        #expect(photo.outfits.map(\.outfit.allItems.count) == [ScreenshotStylistChat.photoOutfit.ids.count])
        #expect(photo.photoDescription != nil)
        for outfit in asked.outfits + photo.outfits {
            #expect(Rules.compositionViolations(of: outfit.outfit).isEmpty, "\(outfit.outfit.id)")
        }
    }
}
