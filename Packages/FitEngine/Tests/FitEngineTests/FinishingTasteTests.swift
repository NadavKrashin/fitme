import Foundation
import Testing
@testable import FitEngine

/// Which extra goes with which clothes: leather, color, pattern, and what a swap keeps.
struct FinishingTasteTests {
    private let clothes = Wardrobe.clothes()

    private func extras(of outfit: Outfit) -> [String] {
        outfit.extras.map(\.id).sorted()
    }

    private func finished(
        _ pool: [Item],
        _ context: OutfitContext = Wardrobe.day(.casual),
        over outfit: Outfit? = nil
    ) -> [String] {
        extras(of: Finishing.finish(outfit ?? clothes, from: pool, context: context))
    }

    // MARK: Belts

    @Test func aBeltNeedsTrousersThatTakeOne() {
        let belt = Wardrobe.extra("belt", .belt, Wardrobe.brown)
        let joggers = Outfit(items: Wardrobe.clothes().items.map { item in
            var item = item
            if item.category == .bottom {
                item.styleTags = [.sporty]
            }
            return item
        })
        let dress = Outfit(items: [
            makeItem("dress", .onePiece, [Wardrobe.navy], formality: 2, warmth: 2),
            makeItem("shoes", .shoes, [Wardrobe.brown], formality: 2, warmth: 2),
        ])

        #expect(finished([belt]) == ["belt"])
        #expect(finished([belt], over: joggers).isEmpty)
        #expect(finished([belt], over: dress).isEmpty)
        #expect(finished([belt], over: Wardrobe.clothes(formality: 1)).isEmpty)
    }

    @Test func theBeltFollowsTheShoes() {
        let belts = [
            Wardrobe.extra("black belt", .belt, Wardrobe.black),
            Wardrobe.extra("brown belt", .belt, "#6B4226"),
        ]

        #expect(finished(belts, over: Wardrobe.clothes(shoes: Wardrobe.brown)) == ["brown belt"])
        #expect(finished(belts, over: Wardrobe.clothes(shoes: Wardrobe.black)) == ["black belt"])
    }

    @Test func aBeltThatFightsDressShoesStaysHome() {
        let smart = Wardrobe.clothes(shoes: Wardrobe.black, formality: 3)
        let brownBelt = Wardrobe.extra("brown belt", .belt, Wardrobe.brown, formality: 3)

        #expect(finished([brownBelt], Wardrobe.day(.smartCasual), over: smart).isEmpty)
        #expect(finished([brownBelt], over: Wardrobe.clothes(shoes: Wardrobe.black)) == ["brown belt"])
    }

    // MARK: Colour, pattern and statement

    @Test func aColourThatClashesIsLeftOut() {
        let greenTop = Outfit(items: clothes.items.map { item in
            item.category == .top ? makeItem("top", .top, [Wardrobe.green], formality: 2, warmth: 2) : item
        })
        let redBag = Wardrobe.extra("red bag", .bag, Wardrobe.red)

        #expect(finished([redBag]) == ["red bag"])
        #expect(finished([redBag], over: greenTop).isEmpty)
    }

    /// A beige scarf with a wide red stripe is an accent, not a neutral (Codex review, 2026-12-03).
    @Test func everyColourOfAnExtraThatReadsAtAGlanceIsJudged() {
        let greenTop = Outfit(items: clothes.items.map { item in
            item.category == .top ? makeItem("top", .top, [Wardrobe.green], formality: 2, warmth: 2) : item
        })
        var striped = Wardrobe.extra("striped scarf", .scarf, Wardrobe.beige)
        striped.colors = [
            ItemColor(hex: Wardrobe.beige, proportion: 0.6),
            ItemColor(hex: Wardrobe.red, proportion: 0.4),
        ]
        let cool = Wardrobe.day(.casual, 14)
        var neutralMood = cool
        neutralMood.palette = .neutral

        #expect(finished([striped], cool) == ["striped scarf"])
        #expect(finished([striped], cool, over: greenTop).isEmpty)
        #expect(finished([striped], neutralMood).isEmpty)
        #expect(finished([Wardrobe.extra("plain scarf", .scarf, Wardrobe.beige)], neutralMood) == ["plain scarf"])
    }

    /// Neutral means no accent extra at all, however muted (Codex review, 2026-12-03: a dusty pink bag passed).
    @Test func neutralMoodLeavesEvenAMutedAccentOut() {
        let pinkBag = Wardrobe.extra("pink bag", .bag, "#D898AF")
        var neutralMood = Wardrobe.day(.casual)
        neutralMood.palette = .neutral
        let blackShoes = Wardrobe.clothes(shoes: Wardrobe.black)

        #expect(finished([pinkBag], over: blackShoes) == ["pink bag"])
        #expect(finished([pinkBag], neutralMood, over: blackShoes).isEmpty)
    }

    /// One accent in the clothes and two more in the bag make three: busy (Codex review, 2026-12-03).
    @Test func anExtraThatBringsTheLookToThreeAccentsIsLeftOut() {
        let orangeTop = Outfit(items: clothes.items.map { item in
            item.category == .top ? makeItem("top", .top, ["#D9772E"], formality: 2, warmth: 2) : item
        })
        var twoTone = Wardrobe.extra("red and yellow bag", .bag, Wardrobe.red)
        twoTone.colors = [ItemColor(hex: Wardrobe.red, proportion: 0.5), ItemColor(hex: "#E3C04A", proportion: 0.5)]
        let plain = Finishing.colorFit(twoTone, with: clothes, palette: .balanced)
        let busy = Finishing.colorFit(twoTone, with: orangeTop, palette: .balanced)
        let weakestPair = [Wardrobe.red, "#E3C04A"].map { hex in
            OutfitScorer.huePairScore(ItemColor(hex: hex).lch, ItemColor(hex: "#D9772E").lch)
        }.min() ?? 0

        #expect(plain >= Finishing.minimumColorFit)
        #expect(isClose(busy, weakestPair - Finishing.thirdAccentCost))
        #expect(finished([twoTone], over: orangeTop).isEmpty)
    }

    @Test func neutralMoodLeavesColourfulExtrasOut() {
        var context = Wardrobe.day(.casual)
        context.palette = .neutral
        let pool = [Wardrobe.extra("red bag", .bag, Wardrobe.red), Wardrobe.extra("belt", .belt, Wardrobe.brown)]

        #expect(finished(pool, context) == ["belt"])
    }

    @Test func colourfulMoodPrefersTheAccent() {
        var context = Wardrobe.day(.casual)
        context.palette = .colorful
        let pool = [Wardrobe.extra("a beige bag", .bag), Wardrobe.extra("red bag", .bag, Wardrobe.red)]

        #expect(finished(pool) == ["a beige bag"])
        #expect(finished(pool, context) == ["red bag"])
    }

    @Test func twoStatementExtrasDoNotLandTogether() {
        let scarf = Wardrobe.extra("scarf", .scarf, Wardrobe.red, warmth: 4, statement: true)
        let loudBag = Wardrobe.extra("loud bag", .bag, Wardrobe.red, statement: true)
        let quietBag = Wardrobe.extra("quiet bag", .bag)
        let cold = Wardrobe.day(.casual, 4)

        #expect(finished([scarf, loudBag], cold) == ["scarf"])
        #expect(finished([scarf, loudBag, quietBag], cold) == ["quiet bag", "scarf"])
    }

    @Test func aPatternedExtraStaysOffAPatternedOutfit() {
        let checkedShirt = Outfit(items: clothes.items.map { item in
            item.category == .top
                ? makeItem("top", .top, [Wardrobe.white], pattern: .check, formality: 2, warmth: 2) : item
        })
        let floral = Wardrobe.extra("floral scarf", .scarf, Wardrobe.grey, pattern: .floral)
        let cool = Wardrobe.day(.casual, 14)

        #expect(finished([floral], cool) == ["floral scarf"])
        #expect(finished([floral], cool, over: checkedShirt).isEmpty)
    }

    @Test func gearDoesNotFinishTailoring() {
        var blazer = makeItem("blazer", .midLayer, [Wardrobe.navy], formality: 3, warmth: 2)
        blazer.styleTags = [.classic]
        let smart = Outfit(items: Wardrobe.clothes(formality: 3).items + [blazer])
        let pool = [
            Wardrobe.extra("trail pack", .bag, Wardrobe.black, formality: 2, styles: [.sporty]),
            Wardrobe.extra("leather bag", .bag, Wardrobe.brown, formality: 3, styles: [.classic]),
        ]

        #expect(finished(pool, Wardrobe.day(.smartCasual), over: smart) == ["leather bag"])
        #expect(finished([pool[0]], Wardrobe.day(.smartCasual), over: smart).isEmpty)
    }

    // MARK: Rules from real closets

    @Test func aRainHatIsForRainAndAHikeTakesASunHatSooner() {
        let cap = Wardrobe.extra("cap", .hat, Wardrobe.navy)
        var rainHat = Wardrobe.extra("rain hat", .hat, Wardrobe.navy)
        rainHat.waterResistant = true

        #expect(finished([cap, rainHat], Wardrobe.day(.casual, 15, rain: 0.8)) == ["rain hat"])
        #expect(finished([cap], Wardrobe.day(.casual, 18)).isEmpty)
        #expect(finished([cap], Wardrobe.day(.hike, 18), over: Wardrobe.clothes(formality: 1)) == ["cap"])
    }

    @Test func aSuedeBagStaysHomeInTheRain() {
        var suede = Wardrobe.extra("suede bag", .bag, Wardrobe.brown)
        suede.fabric = .suede

        #expect(finished([suede]) == ["suede bag"])
        #expect(finished([suede], Wardrobe.day(.casual, 20, rain: 0.8)).isEmpty)
    }

    @Test func aSkirtAndBlackTieTrousersWearNoBelt() {
        let belt = Wardrobe.extra("belt", .belt, Wardrobe.black, formality: 4)
        let named = { (name: String, formality: Int) in
            Outfit(items: Wardrobe.clothes(shoes: Wardrobe.black, formality: formality).items.map { item in
                var item = item
                if item.category == .bottom {
                    item.name = name
                }
                return item
            })
        }

        #expect(finished([belt], Wardrobe.day(.formal), over: named("Suit trousers", 4)) == ["belt"])
        #expect(finished([belt], Wardrobe.day(.formal), over: named("Tuxedo trousers", 5)).isEmpty)
        #expect(finished([belt], Wardrobe.day(.work), over: named("Pencil skirt", 3)).isEmpty)
    }

    /// White sneakers aren't leather to match: with them a brown belt is judged like any neutral extra.
    @Test func theLeatherRuleNeedsLeatherOnBothSides() {
        let brownBelt = Wardrobe.extra("brown belt", .belt, Wardrobe.brown, formality: 3)
        let smartInSneakers = Wardrobe.clothes(shoes: Wardrobe.white, formality: 3)

        #expect(finished([brownBelt], Wardrobe.day(.smartCasual), over: smartInSneakers) == ["brown belt"])
    }

    /// A tan canvas belt isn't brown leather, so black leather shoes don't rule it out (Codex review, 2026-12-03).
    @Test func aCanvasBeltIsNotLeatherToMatch() {
        let smart = Wardrobe.clothes(shoes: Wardrobe.black, formality: 3)
        var canvas = Wardrobe.extra("canvas belt", .belt, "#C19A6B", formality: 3)
        canvas.fabric = .canvas
        var leather = canvas
        leather.id = "leather belt"
        leather.fabric = .leather

        #expect(finished([canvas], Wardrobe.day(.smartCasual), over: smart) == ["canvas belt"])
        #expect(finished([leather], Wardrobe.day(.smartCasual), over: smart).isEmpty)
    }

    @Test func aPlainExtraIsNotBlamedForAClashInTheClothes() {
        let loud = Outfit(items: clothes.items.map { item in
            makeItem(
                item.id,
                item.category,
                [Wardrobe.white],
                pattern: .check,
                formality: 2,
                warmth: 2,
                statement: true
            )
        })

        #expect(finished([Wardrobe.extra("tote", .bag)], over: loud) == ["tote"])
    }

    // MARK: After a swap

    @Test func aClothesSwapKeepsTheExtrasThatStillSuitAndReplacesTheRest() {
        let smart = Wardrobe.clothes(shoes: Wardrobe.brown, formality: 3)
        let pool = [
            Wardrobe.extra("brown belt", .belt, Wardrobe.brown, formality: 3),
            Wardrobe.extra("black belt", .belt, Wardrobe.black, formality: 3),
            Wardrobe.extra("a tote", .bag, formality: 3),
            Wardrobe.extra("b tote", .bag, formality: 3),
        ]
        let context = Wardrobe.day(.smartCasual)
        let worn = Outfit(items: smart.items + [pool[0], pool[3]])
        let blackShoes = Wardrobe.clothes(shoes: Wardrobe.black, formality: 3).items

        let refitted = Finishing.refit(worn, onto: blackShoes, from: pool, context: context)

        #expect(extras(of: refitted) == ["b tote", "black belt"], "the chosen bag stays; the belt follows the shoes")
    }

    /// The scarf no longer suits the new top. Its best replacement is a statement scarf, which must not push out the
    /// statement bag that still suits: the bag stays and the scarf's next best is worn (Codex review, 2026-12-03).
    @Test func aReplacementNeverPushesOutAnExtraThatStillSuits() {
        let cold = Wardrobe.day(.casual, 4)
        let redScarf = Wardrobe.extra("red scarf", .scarf, Wardrobe.red, warmth: 4)
        let loudScarf = Wardrobe.extra("a loud scarf", .scarf, Wardrobe.grey, warmth: 4, statement: true)
        let plainScarf = Wardrobe.extra("plain scarf", .scarf, Wardrobe.grey, warmth: 4)
        let loudBag = Wardrobe.extra("loud bag", .bag, statement: true)
        let worn = Outfit(items: clothes.items + [redScarf, loudBag])
        let greenTop = clothes.items.map { item in
            item.category == .top ? makeItem("top", .top, [Wardrobe.green], formality: 2, warmth: 2) : item
        }

        let refitted = Finishing.refit(
            worn,
            onto: greenTop,
            from: [redScarf, loudScarf, plainScarf, loudBag],
            context: cold
        )

        #expect(extras(of: refitted) == ["loud bag", "plain scarf"])
    }

    @Test func aClothesSwapDoesNotBringBackAnExtraThatWasTakenOff() {
        let pool = [Wardrobe.extra("tote", .bag), Wardrobe.extra("belt", .belt, Wardrobe.brown)]
        let withoutBag = Outfit(items: clothes.items + [pool[1]])

        let refitted = Finishing.refit(withoutBag, onto: clothes.items, from: pool, context: Wardrobe.day(.casual))

        #expect(extras(of: refitted) == ["belt"])
    }

    // MARK: Options for a swap

    @Test func optionsAreEveryExtraOfAKindThatSuitsBestFirst() {
        let pool = [
            Wardrobe.extra("clutch", .bag, formality: 3),
            Wardrobe.extra("tote", .bag),
            Wardrobe.extra("evening bag", .bag, formality: 5),
            Wardrobe.extra("belt", .belt, Wardrobe.brown),
        ]

        let options = Finishing.options(.bag, for: clothes, from: pool, context: Wardrobe.day(.casual))

        #expect(options.map(\.id) == ["tote", "clutch"])
    }
}
