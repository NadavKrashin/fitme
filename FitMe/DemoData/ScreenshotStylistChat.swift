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

    func reply(to _: String, photo: Data?, history _: [ChatExchange], brief: ChatBrief) async throws -> ChatReply {
        if photo != nil {
            return ChatReply(
                text: "The fit is good and the colors are calm. To dress it up, swap the tee for a collared shirt.",
                photoDescription: "Grey tee, dark jeans, white sneakers",
                outfits: Self.chatOutfits([Self.photoOutfit], in: brief.closet)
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
