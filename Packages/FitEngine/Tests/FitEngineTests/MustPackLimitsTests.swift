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
