import FitEngine
import Foundation
import Testing
@testable import FitMe

/// The screenshots' canned chat: real demo pieces, in outfits that hold together.
struct ScreenshotStylistChatTests {
    private func brief() throws -> ChatBrief {
        try ChatBrief(
            closet: DemoCloset.items(), preferences: StylePreferences(), temperatureFeel: .average,
            temperatureUnit: .celsius, weather: nil, today: .now
        )
    }

    @Test func itsOutfitsAreDemoPiecesThatHoldTogether() async throws {
        let chat = ScreenshotStylistChat()

        let asked = try await chat.reply(to: "Dinner?", photos: [], history: [], brief: brief())
        let photo = try await chat.reply(to: "", photos: [Data([1])], history: [], brief: brief())

        // Every id is in the demo closet, and none was left out of its outfit.
        #expect(asked.outfits.map(\.outfit.allItems.count) == ScreenshotStylistChat.outfits.map(\.ids.count))
        #expect(photo.outfits.map(\.outfit.allItems.count) == [ScreenshotStylistChat.photoOutfit.ids.count])
        #expect(photo.photoDescription != nil)
        for outfit in asked.outfits + photo.outfits {
            #expect(Rules.compositionViolations(of: outfit.outfit).isEmpty, "\(outfit.outfit.id)")
        }
    }

    /// Someone writing in Hebrew sees the same outfits with Hebrew words; English is as before.
    @Test func aHebrewMessageGetsHebrewWords() async throws {
        let chat = ScreenshotStylistChat()

        let hebrew = try await chat.reply(to: "מה ללבוש לארוחת ערב?", photos: [], history: [], brief: brief())
        let english = try await chat.reply(to: "Dinner?", photos: [], history: [], brief: brief())

        #expect(hebrew.text == "שתי אפשרויות לארוחת ערב רגועה: אחת קצת יותר מסודרת ואחת קלילה. כמה קר יהיה בערב?")
        #expect(hebrew.outfits.map(\.why) == [
            "הבלייזר מחדד את הצ'ינו, והמוקסינים שומרים על זה רגוע.",
            "כחול כהה מעל ג'ינס כהה, עם סניקרס לבנות שמרימות.",
        ])
        #expect(hebrew.outfits.map(\.outfit) == english.outfits.map(\.outfit))
        #expect(hebrew.outfits.map(\.occasion) == english.outfits.map(\.occasion))
        #expect(english.text == "Two that work tonight: one dressed up a little, one easy.")
        // Right to left isn't Hebrew: Arabic gets the English answer.
        let arabic = try await chat.reply(to: "ماذا ألبس الليلة؟", photos: [], history: [], brief: brief())
        #expect(arabic.text == english.text)
        #expect(arabic.outfits.map(\.why) == english.outfits.map(\.why))
        #expect(english.outfits.map(\.why) == ScreenshotStylistChat.outfits.map(\.why))
    }
}
