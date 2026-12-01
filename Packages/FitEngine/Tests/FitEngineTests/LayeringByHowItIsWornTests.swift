import Foundation
import Testing
@testable import FitEngine

/// Layers the way people wear them: a thin top, at most one bulky layer over it, and a coat for the cold.
struct LayeringByHowItIsWornTests {
    private let tee = makeItem("tee", .top, ["#7E7C78"], warmth: 1)
    private let sweatshirt = makeItem("sweatshirt", .top, ["#1F2A44"], warmth: 3)
    private let hoodie = makeItem("hoodie", .midLayer, ["#8A9A80"], warmth: 3)
    private let workJacket = makeItem("work-jacket", .outerwear, ["#5A5550"], warmth: 2)
    private let coat = makeItem("coat", .outerwear, ["#3A3A3A"], warmth: 5)
    private let jeans = makeItem("jeans", .bottom, ["#2B2B2B"], warmth: 3)
    private let boots = makeItem("boots", .shoes, ["#3B2A20"], warmth: 4)
    private let freezing = Fixtures.context(.casual, Weather(feelsLikeC: -5))

    /// Nadav's Milan day: a quarter-zip sweatshirt worn as the top, a hoodie over it, and a work jacket over both.
    @Test func aSweatshirtDoesntGoUnderAHoodie() {
        let stacked = Outfit(items: [sweatshirt, hoodie, coat, jeans, boots])
        #expect(Rules.violations(of: stacked, context: freezing).contains(.bulkyUnderLayer))
        #expect(Rules.isValid(Outfit(items: [tee, hoodie, coat, jeans, boots]), context: freezing))
        #expect(Rules.isValid(Outfit(items: [sweatshirt, coat, jeans, boots]), context: freezing))
    }

    @Test func aKnitUnderATailoredJacketIsFine() {
        let knit = makeItem("knit", .top, ["#1F2A44"], formality: 3, warmth: 3)
        let blazer = makeItem("blazer", .midLayer, ["#3A3A3A"], formality: 4, warmth: 2)
        let outfit = Outfit(items: [knit, blazer, jeans, boots])
        #expect(!Rules.violations(of: outfit, context: Fixtures.context(.smartCasual, Weather(feelsLikeC: 8)))
            .contains(.bulkyUnderLayer))
    }

    @Test func withoutACoatTheWarmestSensibleOutfitsComeMarkedNotWarmEnough() throws {
        let coatless = [tee, sweatshirt, hoodie, workJacket, jeans, boots]

        let suggestions = OutfitGenerator().suggest(from: coatless, context: freezing)

        #expect(!suggestions.isEmpty)
        #expect(suggestions.allSatisfy { !$0.isWarmEnough })
        #expect(suggestions
            .allSatisfy { !Rules.violations(of: $0.outfit, context: freezing).contains(.bulkyUnderLayer) })
        let warmest = try #require(suggestions.first)
        #expect(Set(warmest.outfit.items.map(\.id)) == ["tee", "hoodie", "work-jacket", "jeans", "boots"])
    }

    @Test func withACoatTheSuggestionsAreWarmEnough() {
        let suggestions = OutfitGenerator().suggest(
            from: [tee, sweatshirt, hoodie, workJacket, coat, jeans, boots],
            context: freezing
        )
        #expect(!suggestions.isEmpty)
        #expect(suggestions.allSatisfy { $0.isWarmEnough })
        #expect(suggestions.allSatisfy { $0.outfit.outerwear == coat })
    }

    @Test func aTripColderThanTheClosetStillDressesEveryDayAndSaysSo() {
        let coatless = [tee, sweatshirt, hoodie, workJacket, jeans, boots]
        let days = Fixtures.days(3, weather: Weather(feelsLikeC: -5), occasions: [.casual])

        let result = PackingOptimizer().pack(closet: coatless, trip: days)

        #expect(result.uncovered.isEmpty)
        #expect(result.tooCold.count == days.count)
    }
}
