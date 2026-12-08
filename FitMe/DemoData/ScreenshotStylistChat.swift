#if STAGING
import FitEngine
import Foundation

/// The stylist chat for screenshots: canned answers from the demo closet, so every run looks the same and none
/// needs the network or Claude.
struct ScreenshotStylistChat: StylistChat {
    /// An outfit by demo closet ids.
    struct Canned {
        let ids: [String]
        let occasion: Occasion
        let why: String
    }

    /// Light blue oxford, navy chinos, white sneakers: a step up from what the photo shows.
    static let photoOutfit = Canned(
        ids: ["t07", "b05", "s01"],
        occasion: .smartCasual,
        why: "A collar and chinos, same easy shoes."
    )
    /// White oxford, navy blazer, beige chinos, suede loafers and a brown belt; navy tee, dark jeans, white sneakers.
    static let outfits = [
        Canned(
            ids: ["t06", "m03", "b04", "s03", "x07"],
            occasion: .date,
            why: "The blazer sharpens the chinos; the loafers keep it relaxed."
        ),
        Canned(ids: ["t04", "b01", "s01"], occasion: .casual, why: "Navy over dark indigo, lifted by white sneakers."),
    ]

    /// The same two outfits, in Hebrew, for a message with Hebrew letters in it: what the chat looks like for someone
    /// writing right to left. Any other language gets the English answer.
    static let hebrewOutfits = [
        Canned(
            ids: outfits[0].ids,
            occasion: outfits[0].occasion,
            why: "הבלייזר מחדד את הצ'ינו, והמוקסינים שומרים על זה רגוע."
        ),
        Canned(
            ids: outfits[1].ids,
            occasion: outfits[1].occasion,
            why: "כחול כהה מעל ג'ינס כהה, עם סניקרס לבנות שמרימות."
        ),
    ]

    func reply(
        to message: String,
        photos: [Data],
        history _: [ChatExchange],
        brief: ChatBrief
    ) async throws -> ChatReply {
        if photos.count > 1 {
            return ChatReply(
                text: "The first is the sharpest; the others are easy and work for the weekend.",
                photoDescription: (1 ... photos.count).map { "Photo \($0): grey tee, dark jeans, white sneakers" }
                    .joined(separator: "; "),
                outfits: []
            )
        }
        if !photos.isEmpty {
            return ChatReply(
                text: "The fit is good and the colors are calm. To dress it up, swap the tee for a collared shirt.",
                photoDescription: "Grey tee, dark jeans, white sneakers",
                outfits: Self.chatOutfits([Self.photoOutfit], in: brief.closet)
            )
        }
        if message.unicodeScalars.contains(where: { (0x0590 ... 0x05FF).contains($0.value) }) {
            return ChatReply(
                text: "שתי אפשרויות לארוחת ערב רגועה: אחת קצת יותר מסודרת ואחת קלילה. כמה קר יהיה בערב?",
                photoDescription: nil,
                outfits: Self.chatOutfits(Self.hebrewOutfits, in: brief.closet)
            )
        }
        return ChatReply(
            text: "Two that work tonight: one dressed up a little, one easy.",
            photoDescription: nil,
            outfits: Self.chatOutfits(Self.outfits, in: brief.closet)
        )
    }

    /// The outfits whose pieces are all in the closet.
    static func chatOutfits(_ outfits: [Canned], in closet: [Item]) -> [ChatOutfit] {
        outfits.compactMap { canned in
            let pieces = canned.ids.compactMap { id in closet.first { $0.id == id } }
            guard pieces.count == canned.ids.count else { return nil }
            return ChatOutfit(outfit: Outfit(items: pieces), occasion: canned.occasion, why: canned.why)
        }
    }
}
#endif
