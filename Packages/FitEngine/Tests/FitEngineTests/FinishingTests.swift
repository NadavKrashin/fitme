import Foundation
import Testing
@testable import FitEngine

/// When an extra is worn at all: the occasion and the weather.
struct FinishingTests {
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

    @Test func aBagThatSuitsFinishesTheOutfitWithoutChangingWhichOutfitItIs() {
        let tote = Wardrobe.extra("tote", .bag)

        let outfit = Finishing.finish(clothes, from: [tote], context: Wardrobe.day(.casual))

        #expect(extras(of: outfit) == ["tote"])
        #expect(outfit.items == clothes.items)
        #expect(outfit.id == clothes.id)
        #expect(outfit.compositionID != clothes.compositionID)
        #expect(outfit != clothes)
    }

    @Test func extrasDoNotChangeTheScore() {
        let context = Wardrobe.day(.casual)
        let outfit = Finishing.finish(clothes, from: [Wardrobe.extra("tote", .bag, Wardrobe.red)], context: context)

        #expect(outfit.extras.count == 1)
        #expect(OutfitScorer().score(outfit, context: context) == OutfitScorer().score(clothes, context: context))
        #expect(Rules.violations(of: outfit, context: context) == Rules.violations(of: clothes, context: context))
    }

    @Test func atMostOneOfEachKindAndTheBetterFitWins() {
        let pool = [
            Wardrobe.extra("clutch", .bag, formality: 3),
            Wardrobe.extra("tote", .bag, formality: 2),
            Wardrobe.extra("belt", .belt, Wardrobe.brown),
        ]

        #expect(finished(pool) == ["belt", "tote"])
    }

    @Test func tiesGoToTheLowerIDWhateverTheOrderOfTheCloset() {
        let pool = [Wardrobe.extra("b", .bag), Wardrobe.extra("a", .bag)]

        #expect(finished(pool) == ["a"])
        #expect(finished(pool.reversed()) == ["a"])
    }

    @Test func noExtraIsBetterThanAWrongOne() {
        let pool = [
            Wardrobe.extra("evening clutch", .bag, formality: 5),
            Wardrobe.extra("in the wash", .bag),
            Wardrobe.extra("sunglasses", .accessory),
        ].map { item in
            var item = item
            item.isAvailable = item.id != "in the wash"
            return item
        }

        #expect(finished(pool).isEmpty)
    }

    @Test func finishingAgainReplacesTheExtrasAlreadyThere() {
        let tote = Wardrobe.extra("tote", .bag)
        let once = Finishing.finish(clothes, from: [tote], context: Wardrobe.day(.casual))

        #expect(extras(of: Finishing.finish(once, from: [], context: Wardrobe.day(.casual))).isEmpty)
        #expect(extras(of: Finishing.finish(once, from: [tote], context: Wardrobe.day(.casual))) == ["tote"])
    }

    // MARK: Weather

    @Test(arguments: [(3.0, true), (7.9, true), (8.0, false), (15.0, false)])
    func aWarmHatIsForTheCold(feelsLikeC: Double, worn: Bool) {
        let beanie = Wardrobe.extra("beanie", .hat, Wardrobe.grey, warmth: 4)
        #expect(finished([beanie], Wardrobe.day(.casual, feelsLikeC)) == (worn ? ["beanie"] : []))
    }

    @Test func aLightHatIsForAHotDryDayOutdoors() {
        let cap = Wardrobe.extra("cap", .hat, Wardrobe.navy)

        #expect(finished([cap], Wardrobe.day(.casual, 28)) == ["cap"])
        #expect(finished([cap], Wardrobe.day(.beach, 28)) == ["cap"])
        #expect(finished([cap], Wardrobe.day(.casual, 23)).isEmpty)
        #expect(finished([cap], Wardrobe.day(.casual, 28, rain: 0.8)).isEmpty)
        #expect(finished([cap], Wardrobe.day(.smartCasual, 28), over: Wardrobe.clothes(formality: 3)).isEmpty)
    }

    @Test func scarvesFollowTheirWeight() {
        let wool = Wardrobe.extra("wool scarf", .scarf, Wardrobe.grey, warmth: 4)
        let silk = Wardrobe.extra("silk scarf", .scarf, Wardrobe.grey, warmth: 1)

        #expect(finished([wool, silk], Wardrobe.day(.casual, 4)) == ["wool scarf"])
        #expect(finished([wool], Wardrobe.day(.casual, 12)).isEmpty)
        #expect(finished([wool, silk], Wardrobe.day(.casual, 14)) == ["silk scarf"])
        #expect(finished([wool, silk], Wardrobe.day(.casual, 22)).isEmpty)
    }

    /// A hat goes on for the cold hour and comes off after, so it follows the day's extremes even when the day
    /// swings too little to change the clothes (Codex review, 2026-12-03).
    @Test func aHatFollowsTheColdestAndWarmestTheDayGets() {
        let beanie = Wardrobe.extra("beanie", .hat, Wardrobe.grey, warmth: 4)
        let cap = Wardrobe.extra("cap", .hat, Wardrobe.navy)
        let coldMorning = Fixtures.context(.casual, Weather(feelsLikeC: 12, dayRange: 4 ... 14))
        let hotAfternoon = Fixtures.context(.casual, Weather(feelsLikeC: 19, dayRange: 18 ... 27))
        let chillyAllDay = Fixtures.context(.casual, Weather(feelsLikeC: 10, dayRange: 7 ... 12))
        let warmLater = Fixtures.context(.casual, Weather(feelsLikeC: 21, dayRange: 20 ... 25))

        #expect(finished([beanie, cap], coldMorning) == ["beanie"])
        #expect(finished([beanie, cap], hotAfternoon) == ["cap"])
        #expect(chillyAllDay.weather.swing == nil)
        #expect(finished([beanie, cap], chillyAllDay) == ["beanie"])
        #expect(finished([beanie, cap], warmLater) == ["cap"])
    }

    @Test func someoneWhoFeelsTheColdGetsTheScarfSooner() {
        let wool = Wardrobe.extra("wool scarf", .scarf, Wardrobe.grey, warmth: 4)
        var profile = StyleProfile()
        profile.temperatureFeel = .runsVeryCold
        var context = Wardrobe.day(.casual, 12)
        #expect(finished([wool], context).isEmpty)

        context.profile = profile

        #expect(finished([wool], context) == ["wool scarf"])
    }

    // MARK: Occasion

    @Test func aRunTakesOnlySportyExtrasAndAHikeARucksack() {
        let gymBag = Wardrobe.extra("gym bag", .bag, Wardrobe.black, formality: 1, styles: [.sporty])
        let tote = Wardrobe.extra("tote", .bag, formality: 1)
        let rucksack = Wardrobe.extra("rucksack", .bag, Wardrobe.black, formality: 1, styles: [.outdoor])
        let belt = Wardrobe.extra("belt", .belt, Wardrobe.brown, formality: 1)
        let kit = Outfit(items: Wardrobe.clothes(formality: 1).items.map { item in
            var item = item
            item.styleTags = [.sporty]
            return item
        })

        #expect(finished([gymBag, tote, rucksack, belt], Wardrobe.day(.sport), over: kit) == ["gym bag"])
        #expect(finished([tote, rucksack], Wardrobe.day(.hike), over: kit) == ["rucksack"])
    }

    @Test func aGymBagIsNotAnEverydayBag() {
        let gymBag = Wardrobe.extra("gym bag", .bag, Wardrobe.black, styles: [.sporty])

        #expect(finished([gymBag]).isEmpty)
        #expect(finished([gymBag], Wardrobe.day(.travel)) == ["gym bag"])
    }

    @Test func aFormalEventTakesOnlyDressyExtras() {
        let suit = Wardrobe.clothes(shoes: Wardrobe.black, formality: 4)
        let pool = [
            Wardrobe.extra("canvas tote", .bag, formality: 2),
            Wardrobe.extra("leather belt", .belt, Wardrobe.black, formality: 4),
            Wardrobe.extra("woven belt", .belt, Wardrobe.black, formality: 2),
        ]

        #expect(finished(pool, Wardrobe.day(.formal), over: suit) == ["leather belt"])
    }
}
