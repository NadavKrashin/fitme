import Foundation
import Testing
@testable import FitEngine

/// The rules that differ between menswear and womenswear dress codes, and a skirt read as a skirt.
struct WomenswearRulesTests {
    private static let everyChoice: [FitEngine.Wardrobe?] = [nil, .menswear, .womenswear, .both]

    private func day(
        _ occasion: Occasion,
        _ feelsLikeC: Double = 20,
        for wardrobe: FitEngine.Wardrobe?
    ) -> OutfitContext {
        var context = Fixtures.context(occasion, Weather(feelsLikeC: feelsLikeC))
        context.profile = StyleProfile(preferences: StylePreferences(wardrobe: wardrobe))
        return context
    }

    private let formalNoJacket = Outfit(items: [WomensPieces.blouse, WomensPieces.trousers, WomensPieces.pumps])

    /// Menswear formal is a tailored jacket; a women's formal outfit is complete without one.
    @Test(arguments: everyChoice)
    func formalNeedsAJacketOnlyInMenswear(_ wardrobe: FitEngine.Wardrobe?) {
        let violations = Rules.violations(of: formalNoJacket, context: day(.formal, for: wardrobe))

        if FitEngine.Wardrobe(chosen: wardrobe) == .menswear {
            #expect(violations == [.occasionMismatch])
        } else {
            #expect(violations.isEmpty)
        }
    }

    /// The menswear dress-code jacket is worn whatever the weather and doesn't count for warmth; in womenswear a
    /// blazer is a layer like any other, so on a hot day it's one too many.
    @Test func aBlazerOnAHotDayIsALayerInWomenswear() {
        let withBlazer = Outfit(items: formalNoJacket.items + [WomensPieces.blazer])

        #expect(Rules.violations(of: withBlazer, context: day(.formal, 30, for: nil)).isEmpty)
        #expect(Rules.violations(of: withBlazer, context: day(.formal, 30, for: .menswear)).isEmpty)
        #expect(Rules.violations(of: withBlazer, context: day(.formal, 30, for: .womenswear)).contains(.unneededLayer))
        #expect(Rules.violations(of: withBlazer, context: day(.formal, 30, for: .both)).contains(.unneededLayer))
    }

    /// Black shoes with formal clothes is a menswear rule; tan pumps with a cream blouse are fine for a woman.
    /// The search leaves a blazer out of a hot formal day before it takes a place among the candidates, where the
    /// dress code doesn't ask for one; on a cool day the weather lets it in for everyone.
    @Test(arguments: everyChoice)
    func aBlazerIsConsideredForAHotFormalDayOnlyInMenswear(_ wardrobe: FitEngine.Wardrobe?) {
        let isMenswear = FitEngine.Wardrobe(chosen: wardrobe) == .menswear

        #expect(Rules.isEligible(WomensPieces.blazer, for: day(.formal, 30, for: wardrobe)) == isMenswear)
        #expect(Rules.isEligible(WomensPieces.blazer, for: day(.formal, 15, for: wardrobe)))
    }

    @Test func formalShoesNeedNotBeBlackInWomenswear() {
        let tan = Outfit(items: [WomensPieces.blouse, WomensPieces.trousers, WomensPieces.tanPumps])
        let scorer = OutfitScorer()
        let unpenalized = scorer.score(tan, context: day(.smartCasual, for: .menswear)).shoes

        #expect(isClose(scorer.score(tan, context: day(.formal, for: nil)).shoes, unpenalized * 0.7))
        #expect(isClose(scorer.score(tan, context: day(.formal, for: .menswear)).shoes, unpenalized * 0.7))
        #expect(isClose(scorer.score(tan, context: day(.formal, for: .womenswear)).shoes, unpenalized))
        #expect(isClose(scorer.score(tan, context: day(.formal, for: .both)).shoes, unpenalized))
    }

    /// Business casual leaves shorts out; a light skirt isn't shorts, whoever's closet it's in.
    @Test(arguments: everyChoice)
    func aLightSkirtGoesToWork(_ wardrobe: FitEngine.Wardrobe?) {
        let skirt = WomensPieces.piece(
            "Black linen skirt",
            .bottom,
            "#1A1A1C",
            formality: 3,
            warmth: 1,
            subcategory: "midi skirt"
        )
        let shorts = WomensPieces.piece("Navy shorts", .bottom, "#1F2A44", formality: 3, warmth: 1)
        let warmWork = day(.work, 25, for: wardrobe)

        #expect(Rules.isEligible(skirt, for: warmWork))
        #expect(!Rules.isEligible(shorts, for: warmWork))
    }

    /// A skirt is told by its name or its type; a skort counts.
    @Test func aSkirtIsToldByItsNameOrType() {
        let byName = WomensPieces.piece("Pleated skirt", .bottom, "#1A1A1C", formality: 3, warmth: 2)
        let byType = WomensPieces.piece(
            "Black linen",
            .bottom,
            "#1A1A1C",
            formality: 3,
            warmth: 2,
            subcategory: "midi skirt"
        )
        let skort = WomensPieces.piece("Tennis skort", .bottom, "#F5F5F2", formality: 1, warmth: 1)
        let shirt = WomensPieces.piece("Skirt-length shirt", .top, "#F5F5F2", formality: 2, warmth: 1)

        #expect(byName.isSkirt && byType.isSkirt && skort.isSkirt)
        #expect(!WomensPieces.trousers.isSkirt)
        #expect(!shirt.isSkirt, "only a bottom is a skirt")
    }

    /// Black trousers and a black skirt are both black bottoms, but one doesn't stand in for the other.
    @Test func trousersDontPlayASkirtsPart() {
        let skirt = WomensPieces.piece("Black midi skirt", .bottom, "#18181A", formality: 4, warmth: 2)
        let otherSkirt = WomensPieces.piece(
            "Black pencil skirt",
            .bottom,
            "#1A1A1C",
            formality: 4,
            warmth: 2
        )

        #expect(!ClosetAnalyzer.owns([WomensPieces.trousers], skirt))
        #expect(!ClosetAnalyzer.owns([skirt], WomensPieces.trousers))
        #expect(ClosetAnalyzer.owns([otherSkirt], skirt))
        #expect(ClosetAnalyzer.playingTheSamePart(in: [WomensPieces.trousers], as: skirt).isEmpty)
        #expect(ClosetAnalyzer.playingTheSamePart(in: [skirt], as: WomensPieces.trousers).isEmpty)
        #expect(ClosetAnalyzer.playingTheSamePart(in: [otherSkirt], as: skirt) == [otherSkirt])
    }
}
