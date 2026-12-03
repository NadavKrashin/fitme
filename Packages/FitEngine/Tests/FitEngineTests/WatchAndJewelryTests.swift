import Foundation
import Testing
@testable import FitEngine

/// Watches and jewelry: worn by occasion, judged by their metal and never by the colors a photo measured on them.
struct WatchAndJewelryTests {
    private let clothes = Wardrobe.clothes()
    /// What a photo of polished gold can measure as: a saturated yellow that clashes with plenty.
    private static let reflection = "#E8C21A"

    private func watch(
        _ id: String,
        metal: MetalTone? = .silver,
        _ hex: String = Wardrobe.grey,
        formality: Int = 2,
        styles: Set<StyleTag> = []
    ) -> Item {
        var item = Wardrobe.extra(id, .watch, hex, formality: formality, styles: styles)
        item.metal = metal
        return item
    }

    private func jewelry(
        _ id: String,
        metal: MetalTone? = .silver,
        _ hex: String = Wardrobe.grey,
        formality: Int = 2,
        statement: Bool = false
    ) -> Item {
        var item = Wardrobe.extra(id, .jewelry, hex, formality: formality, statement: statement)
        item.metal = metal
        return item
    }

    private func finished(
        _ pool: [Item],
        _ context: OutfitContext = Wardrobe.day(.casual),
        over outfit: Outfit? = nil
    ) -> [String] {
        Finishing.finish(outfit ?? clothes, from: pool, context: context).extras.map(\.id).sorted()
    }

    // MARK: What they are

    @Test func theyAreExtrasChosenAfterTheBelt() {
        #expect(ItemCategory.watch.isExtra && ItemCategory.jewelry.isExtra)
        #expect(!ItemCategory.watch.isCore && !ItemCategory.jewelry.isCore)
        #expect(Finishing.order == [.scarf, .hat, .bag, .belt, .watch, .jewelry])
        #expect(!ItemCategory.accessory.isStyled)
    }

    @Test func aWatchAndARingFinishAnOutfitWithoutChangingWhichOutfitItIs() {
        let outfit = Finishing.finish(clothes, from: [watch("watch"), jewelry("ring")], context: Wardrobe.day(.casual))

        #expect(outfit.extras.map(\.id) == ["watch", "ring"])
        #expect(outfit.id == clothes.id)
        #expect(outfit.compositionID != clothes.compositionID)
        #expect(
            OutfitScorer().score(outfit, context: Wardrobe.day(.casual))
                == OutfitScorer().score(clothes, context: Wardrobe.day(.casual))
        )
    }

    @Test func oneWatchAndOnePieceOfJewelryAtMost() {
        let pool = [watch("b watch"), watch("a watch"), jewelry("b chain"), jewelry("a ring")]

        #expect(finished(pool) == ["a ring", "a watch"])
    }

    // MARK: Occasions

    @Test(arguments: [Occasion.sport, .hike, .beach])
    func jewelryIsNotSuggestedForSportAHikeOrTheBeach(occasion: Occasion) {
        let active = Wardrobe.clothes(formality: 1)
        #expect(finished([jewelry("chain", formality: 1)], Wardrobe.day(occasion, 26), over: active).isEmpty)
    }

    @Test func aRunWearsOnlyASportsWatch() {
        let active = Wardrobe.clothes(formality: 1)
        let steel = watch("steel", formality: 2)
        let tracker = watch("tracker", metal: MetalTone.noMetal, Wardrobe.black, formality: 1, styles: [.sporty])
        let field = watch("field", formality: 1, styles: [.outdoor])

        #expect(finished([steel, field], Wardrobe.day(.sport), over: active).isEmpty)
        #expect(finished([steel, field, tracker], Wardrobe.day(.sport), over: active) == ["tracker"])
    }

    @Test(arguments: [Occasion.hike, .beach])
    func aHikeOrTheBeachWearsASportsOrOutdoorWatch(occasion: Occasion) {
        let active = Wardrobe.clothes(formality: 1)
        let plain = watch("plain", formality: 1)
        let field = watch("field", formality: 1, styles: [.outdoor])

        #expect(finished([plain], Wardrobe.day(occasion, 26), over: active).isEmpty)
        #expect(finished([plain, field], Wardrobe.day(occasion, 26), over: active) == ["field"])
    }

    @Test(arguments: [(Occasion.casual, true), (.travel, true), (.work, false), (.smartCasual, false), (.date, false)])
    func aSportsWatchIsForCasualDaysAndTravel(occasion: Occasion, worn: Bool) {
        let tracker = watch("tracker", metal: MetalTone.noMetal, Wardrobe.black, formality: 2, styles: [.sporty])
        let outfit = Wardrobe.clothes(formality: occasion == .casual || occasion == .travel ? 2 : 3)

        #expect(finished([tracker], Wardrobe.day(occasion), over: outfit) == (worn ? ["tracker"] : []))
    }

    /// People own one watch. An everyday steel one goes with a suit; a canvas strap or a fitness tracker doesn't.
    @Test func anEverydayWatchGoesToAFormalEvent() {
        let suit = Wardrobe.clothes(shoes: Wardrobe.black, formality: 4)
        var canvas = watch("canvas strap", formality: 3)
        canvas.fabric = .canvas

        #expect(finished([watch("steel", formality: 3)], Wardrobe.day(.formal), over: suit) == ["steel"])
        #expect(finished([watch("beater", formality: 2)], Wardrobe.day(.formal), over: suit).isEmpty)
        #expect(finished([canvas], Wardrobe.day(.formal), over: suit).isEmpty)
        // Other extras still need to be dressy.
        #expect(finished([Wardrobe.extra("bag", .bag, formality: 3)], Wardrobe.day(.formal), over: suit).isEmpty)
    }

    // MARK: Color and metal

    /// A bag in this yellow clashes with a red shirt; a gold watch that measured as the same yellow doesn't, because
    /// its measured colors are a reflection.
    @Test func aMetalPieceNeverClashesWhateverItsPhotoMeasured() {
        let loud = Outfit(items: [
            makeItem("top", .top, [Wardrobe.red], formality: 2, warmth: 2),
            makeItem("bottom", .bottom, [Wardrobe.green], formality: 2, warmth: 2),
            makeItem("shoes", .shoes, [Wardrobe.brown], formality: 2, warmth: 2),
        ])
        let context = Wardrobe.day(.casual)

        #expect(!Finishing.suits(Wardrobe.extra("bag", .bag, Self.reflection), loud, context: context))
        #expect(Finishing.suits(watch("gold", metal: .gold, Self.reflection), loud, context: context))
        #expect(Finishing.suits(watch("unknown", metal: nil, Self.reflection), loud, context: context))
        #expect(Finishing.mayStillSuit(watch("gold", metal: .gold, Self.reflection), loud, context: context))
    }

    /// A beaded bracelet shows no metal, so its colors are its own and are judged like a bag's.
    @Test func aPieceKnownToShowNoMetalIsJudgedByItsColors() {
        let loud = Outfit(items: [
            makeItem("top", .top, [Wardrobe.red], formality: 2, warmth: 2),
            makeItem("bottom", .bottom, [Wardrobe.green], formality: 2, warmth: 2),
            makeItem("shoes", .shoes, [Wardrobe.brown], formality: 2, warmth: 2),
        ])
        let beads = jewelry("beads", metal: MetalTone.noMetal, Self.reflection)

        #expect(!Finishing.suits(beads, loud, context: Wardrobe.day(.casual)))
        #expect(Finishing.suits(beads, clothes, context: Wardrobe.day(.casual)) ==
            Finishing.suits(Wardrobe.extra("bag", .bag, Self.reflection), clothes, context: Wardrobe.day(.casual)))
    }

    @Test func theNeutralMoodStillWearsMetalButNoColoredBeads() {
        var context = Wardrobe.day(.casual)
        context.palette = .neutral

        #expect(finished([watch("gold", metal: .gold, Self.reflection)], context) == ["gold"])
        #expect(finished([jewelry("beads", metal: MetalTone.noMetal, Wardrobe.red)], context).isEmpty)
    }

    /// Metals that match are preferred and never required: the same answer whichever piece is chosen first.
    @Test func jewelryFollowsTheWatchAndAWatchFollowsTheJewelry() {
        let context = Wardrobe.day(.casual)
        let silverWatch = watch("a silver watch", metal: .silver)
        let goldWatch = watch("b gold watch", metal: .gold)
        let silverRing = jewelry("b silver ring", metal: .silver)
        let goldRing = jewelry("a gold ring", metal: .gold)

        let withSilverWatch = Outfit(items: clothes.items + [silverWatch])
        #expect(
            Finishing.options(.jewelry, for: withSilverWatch, from: [goldRing, silverRing], context: context)
                .map(\.id) == ["b silver ring", "a gold ring"]
        )
        let withGoldRing = Outfit(items: clothes.items + [goldRing])
        #expect(
            Finishing.options(.watch, for: withGoldRing, from: [silverWatch, goldWatch], context: context)
                .map(\.id) == ["b gold watch", "a silver watch"]
        )
        // Mixed metals are a preference, not a reason to go without.
        #expect(finished([silverWatch, goldRing], Wardrobe.day(.smartCasual), over: Wardrobe.clothes(formality: 3))
            == ["a gold ring", "a silver watch"])
    }

    @Test(arguments: [
        (MetalTone.gold, MetalTone.gold, 1.0), (.silver, .silver, 1.0), (.gold, .rose, 0.97),
        (.mixed, .silver, 0.97), (.mixed, .gold, 0.97), (.gold, .silver, 0.9), (.rose, .silver, 0.9),
        (.noMetal, .gold, 1.0),
    ])
    func metalsAgreeTheSameBothWays(first: MetalTone, second: MetalTone, agreement: Double) {
        #expect(MetalTone.agreement(first, second) == agreement)
        #expect(MetalTone.agreement(second, first) == agreement)
    }

    /// A watch or a ring is too small to be one of the outfit's colors: a bag is judged the same with or without it,
    /// in whatever order they were chosen.
    @Test func aWatchIsNeverOneOfTheColorsWorn() {
        let context = Wardrobe.day(.casual)
        let accents = Outfit(items: [
            makeItem("top", .top, [Wardrobe.red], formality: 2, warmth: 2),
            makeItem("bottom", .bottom, [Wardrobe.navy], formality: 2, warmth: 2),
            makeItem("shoes", .shoes, [Wardrobe.brown], formality: 2, warmth: 2),
        ])
        let bag = Wardrobe.extra("bag", .bag, Wardrobe.green)
        let withWatch = Outfit(items: accents.items + [watch("gold", metal: .gold, Self.reflection)])
        let withBeads = Outfit(items: accents.items + [jewelry("beads", metal: MetalTone.noMetal, Self.reflection)])

        let alone = Finishing.colorFit(bag, with: accents, palette: .balanced)
        #expect(Finishing.colorFit(bag, with: withWatch, palette: .balanced) == alone)
        #expect(Finishing.colorFit(bag, with: withBeads, palette: .balanced) == alone)
        #expect(Finishing.fit(of: bag, with: withWatch, context: context) == Finishing.fit(
            of: bag,
            with: accents,
            context: context
        ))
    }

    @Test func statementJewelryIsTheOneStatement() {
        var loudTop = makeItem("top", .top, [Wardrobe.white], formality: 2, warmth: 2)
        loudTop.isStatement = true
        let loud = Outfit(items: [loudTop] + clothes.items.filter { $0.category != .top })
        let chain = jewelry("big chain", statement: true)

        #expect(finished([chain]) == ["big chain"])
        #expect(finished([chain], over: loud).isEmpty)
    }

    // MARK: Swaps and anchors

    @Test func aWatchCanBeSwappedTakenOffAndAddedBack() {
        let context = Wardrobe.day(.casual)
        let steel = watch("a steel")
        let gold = watch("b gold", metal: .gold)
        let generator = OutfitGenerator()
        let worn = Finishing.finish(clothes, from: [steel, gold], context: context)
        #expect(worn.extras.map(\.id) == ["a steel"])

        let swaps = generator.swaps(replacing: steel, in: worn, from: clothes.items + [steel, gold], context: context)
        #expect(swaps.map { $0.outfit.extras.map(\.id) } == [["b gold"], []])

        let bare = Outfit(items: clothes.items)
        let additions = generator.additions(of: .watch, to: bare, from: [steel, gold], context: context)
        #expect(additions.map { $0.outfit.extras.map(\.id) } == [["a steel"], ["b gold"]])
    }

    /// "Outfits with this watch": the watch asked for is the one worn, in place of the one that would win on its
    /// own, and it anchors clothes that a bag in the color its photo measured is dropped from.
    @Test func outfitsWithThisWatchWearItWhateverItsPhotoMeasured() {
        let gold = watch("z gold", metal: .gold, Self.reflection)
        let steel = watch("a steel")
        let sameColorBag = Wardrobe.extra("bag", .bag, Self.reflection)
        let closet = [
            makeItem("top", .top, [Wardrobe.red], formality: 2, warmth: 2),
            makeItem("bottom", .bottom, [Wardrobe.navy], formality: 2, warmth: 2),
            makeItem("shoes", .shoes, [Wardrobe.brown], formality: 2, warmth: 2),
            gold, steel, sameColorBag,
        ]
        let context = Wardrobe.day(.casual)
        let generator = OutfitGenerator()

        let unasked = generator.suggest(from: closet, context: context)
        #expect(unasked.map { $0.outfit.extras.map(\.id) } == [["a steel"]], "ties go to the lower id, and no bag")

        let outfits = generator.suggest(from: closet, context: context, mustInclude: gold)
        #expect(outfits.map { $0.outfit.extras.map(\.id) } == [["z gold"]])
        #expect(generator.suggest(from: closet, context: context, mustInclude: sameColorBag).isEmpty)
    }

    // MARK: Trips

    /// A second watch is packed only when it finishes a day the first can't.
    @Test func aTripPacksOneWatchUnlessADayNeedsAnother() {
        let closet = Fixtures.closet + [
            watch("a steel"), watch("b gold", metal: .gold), jewelry("ring"),
            watch("c tracker", metal: MetalTone.noMetal, Wardrobe.black, formality: 1, styles: [.sporty]),
        ]
        let adornments = { (result: PackingResult) in
            result.items.filter { $0.category == .watch || $0.category == .jewelry }.map(\.id).sorted()
        }

        let city = Fixtures.days(3, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        let cityBag = PackingOptimizer().pack(closet: closet, trip: city)
        #expect(adornments(cityBag) == ["a steel", "ring"])
        #expect(cityBag.assignments.allSatisfy { $0.outfit?.outfit.extras.contains { $0.id == "a steel" } == true })

        let active = city + Fixtures.days(1, weather: Weather(feelsLikeC: 21), occasions: [.sport], from: 3)
        let activeBag = PackingOptimizer().pack(closet: closet, trip: active)
        #expect(activeBag.uncovered.isEmpty)
        #expect(adornments(activeBag) == ["a steel", "c tracker", "ring"])
        let run = activeBag.assignments.first { $0.occasion == .sport }?.outfit?.outfit.extras.map(\.id) ?? []
        #expect(run.contains("c tracker") && !run.contains("ring"))
    }

    /// Packing the clothes doesn't depend on what watches are in the closet.
    @Test func watchesAndJewelryDoNotChangeTheClothesPacked() {
        let trip = Fixtures.days(4, weather: Weather(feelsLikeC: 18), occasions: [.casual, .smartCasual])
        let plain = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let adorned = PackingOptimizer().pack(
            closet: Fixtures.closet + [watch("steel", formality: 3), jewelry("ring")],
            trip: trip
        )

        #expect(adorned.items.filter(\.category.isCore) == plain.items.filter(\.category.isCore))
        #expect(adorned.assignments.map(\.outfit?.id) == plain.assignments.map(\.outfit?.id))
    }

    // MARK: Stored

    @Test func metalIsKeptAndAPieceSavedBeforeItHasNone() throws {
        let gold = watch("gold", metal: .gold)
        let decoded = try JSONDecoder().decode(Item.self, from: JSONEncoder().encode(gold))
        #expect(decoded.metal == .gold)
        #expect(decoded.hasSameDetails(as: gold))

        let old = """
        {"id":"w","name":"Watch","category":"accessory","colors":[{"hex":"#888888"}],"formality":3,"warmth":1}
        """
        #expect(try JSONDecoder().decode(Item.self, from: Data(old.utf8)).metal == nil)
        #expect(try JSONDecoder().decode(MetalTone.self, from: Data(#""none""#.utf8)) == .noMetal)
    }

    @Test func theyTakeAlmostNoRoomInABag() {
        #expect(watch("w").packingCost < Wardrobe.extra("belt", .belt).packingCost)
        #expect(jewelry("j").packingCost < watch("w").packingCost)
    }
}
