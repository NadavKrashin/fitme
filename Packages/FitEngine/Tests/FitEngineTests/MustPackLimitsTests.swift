import Foundation
import Testing
@testable import FitEngine

/// Pieces the user will bring can go over a bag limit (four pairs of shoes, three jackets in a carry-on). They use up
/// their own category's allowance; the rest of the bag is still packed around them.
struct MustPackLimitsTests {
    private let days = Fixtures.days(4, weather: .mild, occasions: [.casual])

    private func pack(mustPack: [Item], options base: PackingOptions = PackingOptions()) -> PackingResult {
        var options = base
        options.mustPack = Set(mustPack.map(\.id))
        return PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: days)
    }

    @Test func moreShoesThanTheLimitStillGetADressedTrip() {
        let shoes = Array(Fixtures.closet.filter { $0.category == .shoes }.prefix(4))

        let result = pack(mustPack: shoes)

        #expect(result.uncovered.isEmpty)
        #expect(result.items.count(where: { $0.category == .shoes }) == shoes.count, "no shoes beyond the user's")
        #expect(result.items.contains { $0.category == .top })
    }

    @Test func threeJacketsInACarryOnGetNoFourthAndStillADressedTrip() {
        let jackets = Array(Fixtures.closet.filter { $0.category == .outerwear }.prefix(3))

        let result = pack(mustPack: jackets, options: .carryOn)

        #expect(result.uncovered.isEmpty)
        #expect(result.items.count(where: { $0.category == .outerwear }) == jackets.count)
        #expect(result.items.count(where: { $0.category == .shoes }) <= PackingOptions.carryOn.maxShoes)
        #expect(result.assignments.allSatisfy { $0.outfit?.isWarmEnough != false })
    }
}

struct RejectedSwapTests {
    /// ✕ on an outfit keeps it out of the feed; swapping a piece of a neighbouring outfit mustn't rebuild it.
    @Test func swapsNeverRebuildARejectedOutfit() throws {
        let generator = OutfitGenerator()
        let plain = OutfitContext(occasion: .casual, weather: .mild, date: Fixtures.startDate)
        let rejected = try #require(generator.suggest(from: Fixtures.closet, context: plain, limit: 1).first)
        var profile = StyleProfile()
        profile.record(.disliked, for: rejected.outfit, on: Fixtures.startDate)
        let context = OutfitContext(occasion: .casual, weather: .mild, date: Fixtures.startDate, profile: profile)

        let neighbour = try #require(generator.suggest(from: Fixtures.closet, context: context, limit: 20).first {
            $0.outfit.items.count(where: { !rejected.outfit.items.contains($0) }) == 1
        })
        let piece = try #require(neighbour.outfit.items.first { !rejected.outfit.items.contains($0) })

        let swaps = generator.swaps(
            replacing: piece,
            in: neighbour.outfit,
            from: Fixtures.closet,
            context: context,
            limit: 50
        )

        #expect(!swaps.isEmpty)
        #expect(!swaps.contains { $0.id == rejected.id })
    }
}

/// The cold fallback and the bag limits, found by a Codex review (2026-12-03). A carry-on takes one jacket.
struct ColdFallbackLimitsTests {
    private let days = Fixtures.days(2, weather: Weather(feelsLikeC: -5), occasions: [.casual])
    private let trousers = makeItem("trousers", .bottom, ["#2B2B2B"], warmth: 3)
    private let boots = makeItem("boots", .shoes, ["#3B2A20"], warmth: 3)
    private let windbreaker = makeItem("windbreaker", .outerwear, ["#3A4A5A"], warmth: 2)
    private let coat = makeItem("coat", .outerwear, ["#1F2A3A"], warmth: 5)

    private func pack(_ closet: [Item], mustPack: [Item]) -> PackingResult {
        var options = PackingOptions.carryOn
        options.mustPack = Set(mustPack.map(\.id))
        return PackingOptimizer(options: options).pack(closet: closet, trip: days)
    }

    /// The closet has a coat warm enough, but the bag's one jacket is the windbreaker the user is bringing. The days
    /// stay undressed: dressing them in the windbreaker would say the closet has nothing warm enough, and it does.
    @Test func aDayTheBagCantDressButTheClosetCouldIsNotCalledTooCold() {
        let jumper = makeItem("jumper", .top, ["#7E7C78"], warmth: 3)
        let pinned = [windbreaker, jumper, trousers, boots]

        let result = pack(pinned + [coat], mustPack: pinned)

        #expect(result.tooCold.isEmpty)
        #expect(result.uncovered.count == days.count)
        #expect(result.uncovered.allSatisfy { $0.closetCouldDress }, "the coat is at home, not missing")
    }

    /// With the whole closet packed, nothing is left at home: when no outfit is good enough, the closet is what's
    /// short (Codex review, 2026-12-03).
    @Test func withEverythingPackedNothingIsLeftAtHome() {
        var options = PackingOptions()
        options.scoreThreshold = 101
        options.mustPack = Set(Fixtures.closet.map(\.id))

        let result = PackingOptimizer(options: options)
            .pack(closet: Fixtures.closet, trip: Fixtures.days(2, weather: .mild, occasions: [.casual]))

        #expect(!result.uncovered.isEmpty)
        #expect(!result.uncovered.contains { $0.closetCouldDress })
    }

    /// Without shoes the closet can't dress the day at all: that's something the closet lacks, not the bag.
    @Test func aDayTheClosetCantDressIsNotPutOnTheBag() {
        let jumper = makeItem("jumper", .top, ["#7E7C78"], warmth: 3)

        let result = pack([jumper, coat, trousers], mustPack: [])

        #expect(result.uncovered.count == days.count)
        #expect(!result.uncovered.contains { $0.closetCouldDress })
    }

    /// Nothing in the closet is warm enough. The coat is the warmest jacket but the windbreaker already fills the
    /// bag's jacket slot, so the warmest outfit that fits is the windbreaker's: pack the rest of it.
    @Test func theWarmestFallbackIsTheWarmestThatFitsTheBag() {
        let tee = makeItem("tee", .top, ["#F2F0EA"], warmth: 1)

        let result = pack([windbreaker, tee, coat, trousers, boots], mustPack: [windbreaker])

        #expect(result.uncovered.isEmpty)
        #expect(result.tooCold.count == days.count)
        #expect(Set(result.items.map(\.id)) == ["windbreaker", "tee", "trousers", "boots"])
    }
}
