import FitEngine
import Foundation

/// What Your style shows about a profile and a closet, worked out apart from the screen so it can be tested.
enum StyleSummary {
    /// How many pieces of clothing (and shoes) have each color as their main one: the pieces a color choice applies
    /// to. The families are the app's own, so "beige" chinos may count under khaki.
    static func pieceCounts(in closet: [Item]) -> [ColorFamily: Int] {
        closet.filter(\.category.isCore).compactMap { $0.primaryColor?.family }
            .reduce(into: [:]) { counts, family in counts[family, default: 0] += 1 }
    }

    /// Up to `limit` of the user's outfits that wear a pairing's two colors, from lists of item ids (saved outfits
    /// first, then worn ones), each outfit once. They illustrate the pairing; they aren't where it was learned.
    static func outfits(
        showing pairing: ColorPairing,
        profile: StyleProfile,
        among itemIDLists: [[String]],
        itemsByID: [String: Item],
        limit: Int = 2
    ) -> [Outfit] {
        var seen = Set<String>()
        var found: [Outfit] = []
        for ids in itemIDLists where found.count < limit {
            let outfit = Outfit(items: ids.compactMap { itemsByID[$0] })
            if profile.shows(pairing, in: outfit), seen.insert(outfit.id).inserted {
                found.append(outfit)
            }
        }
        return found
    }

    /// An outfit hidden with ✕: the id it was hidden under, and the outfit as its pieces are now, to show. The two
    /// ids differ once a piece was moved to another category, and bringing it back goes by the first.
    struct HiddenOutfit: Identifiable, Equatable {
        let id: String
        let outfit: Outfit
    }

    /// The outfits hidden with ✕ whose every piece is still in the closet.
    static func hiddenOutfits(_ profile: StyleProfile, itemsByID: [String: Item]) -> [HiddenOutfit] {
        profile.rejectedOutfitIDs.sorted().compactMap { id in
            let pieces = id.split(separator: "+").map { itemsByID[String($0)] }
            guard !pieces.isEmpty, !pieces.contains(where: { $0 == nil }) else { return nil }
            return HiddenOutfit(id: id, outfit: Outfit(items: pieces.compactMap(\.self)))
        }
    }

    /// One line for the link to Your style: "2 colors you love, 1 you avoid · 3 learned pairings · 2 hidden outfits".
    static func line(for profile: StyleProfile, hiddenCount: Int, on date: Date = .now) -> String {
        let preferences = profile.preferences
        let learned = profile.colorPairings(on: date)
        var parts: [String] = []
        if !preferences.lovedColors.isEmpty {
            parts.append(counted(preferences.lovedColors.count, "color") + " you love")
        }
        if !preferences.avoidedColors.isEmpty {
            parts.append(
                parts.isEmpty ? counted(preferences.avoidedColors.count, "color") + " you avoid"
                    : "\(preferences.avoidedColors.count) you avoid"
            )
        }
        var line = parts.joined(separator: ", ")
        var rest: [String] = []
        if !preferences.styles.isEmpty {
            rest.append(preferences.styles.map(\.title).sorted().joined(separator: ", ").lowercased())
        }
        let pairings = learned.liked.count + learned.disliked.count
        if pairings > 0 {
            rest.append(counted(pairings, "learned pairing"))
        }
        if hiddenCount > 0 {
            rest.append(counted(hiddenCount, "hidden outfit"))
        }
        line = ([line] + rest).filter { !$0.isEmpty }.joined(separator: " · ")
        return line.isEmpty ? "Tell FitMe the colors you love and avoid, and see what it learned." : line
    }

    /// "1 color", "3 colors".
    private static func counted(_ count: Int, _ singular: String) -> String {
        "\(count) \(singular)\(count == 1 ? "" : "s")"
    }
}
