import Foundation
import Testing
@testable import FitEngine

/// Extras in suggestions, swaps and trip alternatives.
struct GeneratorExtrasTests {
    private let generator = OutfitGenerator()
    private let extras = [
        Wardrobe.extra("x-tote", .bag, Wardrobe.beige),
        Wardrobe.extra("x-work bag", .bag, Wardrobe.brown, formality: 3),
        Wardrobe.extra("x-brown belt", .belt, Wardrobe.brown),
        Wardrobe.extra("x-black belt", .belt, Wardrobe.black),
        Wardrobe.extra("x-beanie", .hat, Wardrobe.grey, warmth: 4),
        Wardrobe.extra("x-scarf", .scarf, Wardrobe.grey, warmth: 4),
    ]

    private var closet: [Item] {
        Fixtures.closet + extras
    }

    @Test func suggestionsAreTheSameOutfitsWithExtrasAdded() {
        let context = Fixtures.context(.casual)
        let plain = generator.suggest(from: Fixtures.closet, context: context)
        let finished = generator.suggest(from: closet, context: context)

        #expect(finished.map(\.id) == plain.map(\.id))
        #expect(finished.map(\.score) == plain.map(\.score))
        #expect(plain.allSatisfy { $0.outfit.extras.isEmpty })
        #expect(finished.allSatisfy { !$0.outfit.extras.isEmpty })
        #expect(finished.allSatisfy { Set($0.outfit.extras.map(\.category)).count == $0.outfit.extras.count })
    }

    @Test func aColdDayAddsTheHatAndScarf() throws {
        let cold = Fixtures.context(.casual, Weather(feelsLikeC: 2))
        let best = try #require(generator.suggest(from: closet, context: cold, limit: 1).first)

        #expect(best.outfit.extras.map(\.category).contains(.hat))
        #expect(best.outfit.extras.map(\.category).contains(.scarf))
    }

    @Test func outfitsWithABagAreOnesItSuitsAndAllWearIt() {
        let workBag = extras[1]
        let context = Fixtures.context(.smartCasual)

        let outfits = generator.suggest(from: closet, context: context, limit: 5, mustInclude: workBag)

        #expect(outfits.count == 5)
        #expect(outfits.allSatisfy { $0.outfit.extras.contains(workBag) })
        #expect(outfits.allSatisfy { Finishing.suits(workBag, $0.outfit, context: context) })
    }

    @Test func anExtraTheDayDoesNotCallForHasNoOutfits() {
        let beanie = extras[4]
        let warm = Fixtures.context(.casual, Weather(feelsLikeC: 25))

        #expect(generator.suggest(from: closet, context: warm, mustInclude: beanie).isEmpty)
    }

    /// A bag that suits few outfits still gets them: it's checked before the best five are picked.
    @Test func aBagThatSuitsFewOutfitsStillGetsThem() {
        let context = Fixtures.context(.casual)
        let plain = generator.suggest(from: Fixtures.closet, context: context)
        var red = Wardrobe.extra("x-red bag", .bag, Wardrobe.red)
        red.isStatement = true

        let outfits = generator.suggest(from: Fixtures.closet + [red], context: context, mustInclude: red)

        #expect(!outfits.isEmpty)
        #expect(outfits.allSatisfy { $0.outfit.extras == [red] || $0.outfit.extras.contains(red) })
        #expect(outfits.map(\.id) != plain.map(\.id), "the usual five include outfits a red statement bag doesn't suit")
    }

    /// With room for one top-and-trousers pair, the ordinary search keeps the green shirt (the better silhouette),
    /// which a red bag clashes with. Asked for outfits with the bag, pairs it can never suit are dropped first, so
    /// the white shirt gets the room (Codex review, 2026-12-03).
    @Test func theSearchKeepsRoomForOutfitsTheBagSuits() {
        let narrow = OutfitGenerator(beamWidth: 1)
        let context = Wardrobe.day(.casual)
        let closet = [
            makeItem("green shirt", .top, [Wardrobe.green], warmth: 2),
            makeItem("white shirt", .top, [Wardrobe.white], warmth: 2, fit: .oversized),
            makeItem("trousers", .bottom, [Wardrobe.navy], warmth: 2, fit: .relaxed),
            makeItem("shoes", .shoes, [Wardrobe.brown], warmth: 2),
        ]
        let redBag = Wardrobe.extra("red bag", .bag, Wardrobe.red)

        let usual = narrow.suggest(from: closet + [redBag], context: context)
        let withTheBag = narrow.suggest(from: closet + [redBag], context: context, mustInclude: redBag)

        #expect(usual.map(\.outfit.top?.id) == ["green shirt"])
        #expect(usual.first?.outfit.extras.isEmpty == true)
        #expect(withTheBag.map(\.outfit.top?.id) == ["white shirt"])
        #expect(withTheBag.first?.outfit.extras == [redBag])
    }

    /// A black belt with a red stripe clashes with the green shirt on color alone, but black leather shoes settle a
    /// leather belt: the search must not drop the shirt before the shoes are chosen (Codex review, 2026-12-03).
    @Test func aBeltIsNotRuledOutBeforeTheShoesAreKnown() {
        let narrow = OutfitGenerator(beamWidth: 1)
        let closet = [
            makeItem("green shirt", .top, [Wardrobe.green], warmth: 2),
            makeItem("trousers", .bottom, [Wardrobe.navy], warmth: 2),
            makeItem("black shoes", .shoes, [Wardrobe.black], warmth: 2),
        ]
        var belt = Wardrobe.extra("striped belt", .belt, Wardrobe.black)
        belt.colors = [ItemColor(hex: Wardrobe.black, proportion: 0.7), ItemColor(hex: Wardrobe.red, proportion: 0.3)]

        let outfits = narrow.suggest(from: closet + [belt], context: Wardrobe.day(.casual), mustInclude: belt)

        #expect(outfits.map(\.outfit.extras) == [[belt]])
    }

    @Test func swappingAnExtraOffersTheOthersOfItsKindThenGoingWithout() throws {
        let context = Fixtures.context(.casual)
        let outfit = try #require(generator.suggest(from: closet, context: context, limit: 1).first).outfit
        let bag = try #require(outfit.extras.first { $0.category == .bag })

        let swaps = generator.swaps(replacing: bag, in: outfit, from: closet, context: context)

        #expect(swaps.count >= 2)
        #expect(swaps.allSatisfy { $0.id == outfit.id }, "the clothes don't change")
        #expect(Set(swaps.map(\.outfit.compositionID)).count == swaps.count)
        #expect(swaps.dropLast().allSatisfy { $0.outfit.extras.contains { $0.category == .bag && $0 != bag } })
        #expect(swaps.last?.outfit.extras.contains { $0.category == .bag } == false)
        #expect(swaps.allSatisfy { option in
            option.outfit.extras.filter { $0.category != .bag } == outfit.extras.filter { $0.category != .bag }
        })
    }

    @Test func anExtraTakenOffCanBeAddedBack() throws {
        let context = Fixtures.context(.casual)
        let outfit = try #require(generator.suggest(from: closet, context: context, limit: 1).first).outfit
        let bag = try #require(outfit.extras.first { $0.category == .bag })
        let without = Outfit(items: outfit.allItems.filter { $0 != bag })

        let additions = generator.additions(of: .bag, to: without, from: closet, context: context)

        #expect(additions.first?.outfit == outfit, "the best bag is the one the outfit came with")
        #expect(additions.allSatisfy { $0.id == outfit.id && $0.outfit.extras.count == outfit.extras.count })
        #expect(generator.additions(of: .hat, to: outfit, from: closet, context: context).isEmpty, "no hat at 20°")
    }

    @Test func swappingShoesKeepsTheBagAndRefitsTheBelt() throws {
        let context = Fixtures.context(.smartCasual)
        // The first suggestion in leather shoes and a belt (a skirt or sneakers wouldn't show the rule).
        let outfit = try #require(generator.suggest(from: closet, context: context).map(\.outfit).first { outfit in
            outfit.shoes.flatMap(LeatherTone.init) != nil && outfit.extras.contains { $0.category == .belt }
        })
        let shoes = try #require(outfit.shoes)
        let leather = try #require(LeatherTone(shoes))
        let belt = try #require(outfit.extras.first { $0.category == .belt })
        let bag = try #require(outfit.extras.first { $0.category == .bag })

        let swaps = generator.swaps(replacing: shoes, in: outfit, from: closet, context: context)
        let inTheOtherLeather = try #require(swaps.first { swap in
            swap.outfit.shoes.flatMap(LeatherTone.init).map { $0 != leather } ?? false
        })

        #expect(swaps.allSatisfy { $0.outfit.extras.contains(bag) })
        #expect(LeatherTone(belt) == leather)
        let newBelt = try #require(inTheOtherLeather.outfit.extras.first { $0.category == .belt })
        #expect(newBelt != belt)
        #expect(LeatherTone(newBelt) == inTheOtherLeather.outfit.shoes.flatMap(LeatherTone.init))
    }

    /// Editing only the extras must not hide that the clothes are too cold (Codex review, 2026-12-03).
    @Test func editingExtrasKeepsTheNotWarmEnoughMark() throws {
        let lightClothes = Fixtures.closet.filter { $0.warmth <= 2 }
        let freezing = Fixtures.context(.casual, Weather(feelsLikeC: -8))
        let best = try #require(generator.suggest(from: lightClothes + extras, context: freezing, limit: 1).first)
        let beanie = try #require(best.outfit.extras.first { $0.category == .hat })
        let withoutHat = Outfit(items: best.outfit.allItems.filter { $0 != beanie })

        let swaps = generator.swaps(replacing: beanie, in: best.outfit, from: lightClothes + extras, context: freezing)
        let additions = generator
            .additions(of: .hat, to: withoutHat, from: lightClothes + extras, context: freezing)

        #expect(!best.isWarmEnough)
        #expect(!swaps.isEmpty && swaps.allSatisfy { !$0.isWarmEnough })
        #expect(!additions.isEmpty && additions.allSatisfy { !$0.isWarmEnough })
    }

    @Test func extraSwapsHonourTheirLimitAndAnOutfitNeverGetsTwoOfAKind() throws {
        let context = Fixtures.context(.casual)
        let outfit = try #require(generator.suggest(from: closet, context: context, limit: 1).first).outfit
        let bag = try #require(outfit.extras.first { $0.category == .bag })
        let bags = (0 ..< 12).map { Wardrobe.extra("x-bag \($0)", .bag, Wardrobe.beige) }

        #expect(generator.swaps(replacing: bag, in: outfit, from: closet, context: context, limit: 0).isEmpty)
        #expect(generator.swaps(replacing: bag, in: outfit, from: closet, context: context, limit: 1).count == 1)
        #expect(generator.swaps(replacing: bag, in: outfit, from: closet + bags, context: context, limit: 12)
            .count == 12)
        #expect(generator.additions(of: .bag, to: outfit, from: closet, context: context).isEmpty)
    }

    @Test func tripAlternativesWearOnlyExtrasInTheBag() throws {
        let context = Fixtures.context(.casual, Weather(feelsLikeC: 18))
        let packedClothes = PackingOptimizer()
            .pack(closet: Fixtures.closet, trip: Fixtures.days(4, weather: context.weather, occasions: [.casual]))
        let current = try #require(packedClothes.assignments.first?.outfit).outfit
        let bag = packedClothes.items + [extras[0]]

        let alternatives = generator.alternatives(to: current, from: bag, context: context)

        #expect(!alternatives.isEmpty)
        #expect(alternatives.allSatisfy { $0.outfit.extras == [extras[0]] })
    }

    @Test func theWarmestFallbackIsFinishedAndStillMarkedTooCold() throws {
        let lightClothes = Fixtures.closet.filter { $0.warmth <= 2 }
        let freezing = Fixtures.context(.casual, Weather(feelsLikeC: -8))

        let best = try #require(generator.suggest(from: lightClothes + extras, context: freezing, limit: 1).first)

        #expect(!best.isWarmEnough)
        #expect(best.outfit.extras.contains(extras[4]))
    }
}
