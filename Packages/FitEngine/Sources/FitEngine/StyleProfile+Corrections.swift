import Foundation

/// Corrections the user makes on Your style to what FitMe learned.
public extension StyleProfile {
    /// Removes one learned color pairing ("you skip beige with grey"). What was learned about the exact pieces stays:
    /// it belongs to them and fades on its own.
    mutating func forget(_ pairing: ColorPairing, asOf date: Date) {
        let key = [pairing.first.rawValue, pairing.second.rawValue].sorted().joined(separator: "|")
        colorAffinity[key] = nil
        colorPairingsForgottenAt[key] = date
        correctedAt = date
    }

    /// Makes an outfit hidden with ✕ eligible again, and drops any learned dislike of its own pairs of pieces: left
    /// in place, that dislike would keep the outfit off the list it was just brought back to. The ✕ can't be undone
    /// exactly by now (its nudge has faded and mixed with other reactions), so the pairs go back to no opinion, and
    /// taking back an older reaction to one of them (un-saving an outfit that shares the pair) leaves it there. What
    /// was learned about its colors is left to fade.
    ///
    /// `id` is the id the outfit was hidden under, which lists the pieces it had then. Rebuilt from the closet today
    /// it may differ: a piece since filed as a bag is no longer one of its clothes.
    mutating func bringBack(hiddenAs id: String, asOf date: Date) {
        rejectedOutfitIDs.remove(id)
        let pieces = id.split(separator: "+").map(String.init)
        for (index, first) in pieces.enumerated() {
            for second in pieces[(index + 1)...] {
                let key = Self.key(first, second)
                guard (pairAffinity[key] ?? 0) < 0 else { continue }
                pairAffinity[key] = nil
                pairsForgottenAt[key] = date
            }
        }
        correctedAt = date
    }

    mutating func bringBack(_ outfit: Outfit, asOf date: Date) {
        bringBack(hiddenAs: outfit.id, asOf: date)
    }

    /// Whether an outfit wears two pieces in the pairing's two colors, by the rule the learning uses (each piece's
    /// main color; two pieces of one color for a tonal pairing).
    func shows(_ pairing: ColorPairing, in outfit: Outfit) -> Bool {
        let key = [pairing.first.rawValue, pairing.second.rawValue].sorted().joined(separator: "|")
        return Self.pairs(outfit.items).contains { Self.colorKey($0, $1) == key }
    }
}
