import Foundation

public extension OutfitGenerator {
    /// The outfit with each extra of a kind it doesn't wear that suits it, best fit first: what "Add a bag" offers,
    /// and what a bag can be swapped for. Empty when it already wears one of that kind.
    func additions(
        of category: ItemCategory,
        to outfit: Outfit,
        from closet: [Item],
        context: OutfitContext,
        limit: Int = 8
    ) -> [ScoredOutfit] {
        guard !outfit.extras.contains(where: { $0.category == category }) else { return [] }
        let asWorn = scoredAsWorn(outfit, context: context)
        return Finishing.options(category, for: outfit, from: closet, context: context)
            .prefix(max(limit, 0))
            .map { asWorn.wearing(Outfit(items: outfit.allItems + [$0])) }
    }

    /// An outfit whose extras were edited, scored as its clothes are and still marked when they aren't warm enough
    /// for the day: extras change neither.
    internal func scoredAsWorn(_ outfit: Outfit, context: OutfitContext) -> ScoredOutfit {
        ScoredOutfit(
            outfit: outfit,
            breakdown: scorer.score(outfit, context: context),
            isWarmEnough: !Rules.violations(of: outfit, context: context).contains(.tooCold)
        )
    }
}
