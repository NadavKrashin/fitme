import Foundation
import Testing
@testable import FitEngine

/// Stated taste never costs a day its outfit (Codex's second review of Your style, 2026-12-03).
struct StyleCoverageTests {
    /// Two days of casual and work, then a workout, with room for two pairs of shoes. Taste chooses among outfits and
    /// so among shoes, and a pair chosen for its color can take the place the trainers needed. Each of these left the
    /// workout undressed before; packing without taste dresses every day.
    @Test(arguments: [
        StylePreferences(avoidedColors: [.white]),
        StylePreferences(avoidedColors: [.navy]),
        StylePreferences(lovedColors: [.brown]),
        StylePreferences(lovedColors: [.black]),
    ])
    func aTripCoversAsManyDaysWhateverWasStated(_ preferences: StylePreferences) {
        let mild = Weather(feelsLikeC: 18)
        let trip = Fixtures.days(2, weather: mild, occasions: [.casual, .work])
            + Fixtures.days(1, weather: mild, occasions: [.sport], from: 2)
        var options = PackingOptions()
        options.maxShoes = 2
        let optimizer = PackingOptimizer(options: options)

        let closet = Fixtures.closet
        let plain = optimizer.pack(closet: closet, trip: trip, profile: StyleProfile())
        let stated = optimizer.pack(closet: closet, trip: trip, profile: StyleProfile(preferences: preferences))

        #expect(plain.uncovered.isEmpty)
        #expect(stated.uncovered.count <= plain.uncovered.count)
    }

    /// On a day colder than anything in the closet (here, one with no coats), FitMe offers the warmest it has. Taste
    /// is set aside for such a day: steering the search by it found colder outfits (avoiding charcoal) or fewer, and
    /// ordering by it could put a sweater in a loved color ahead of a warmer one.
    @Test(arguments: [1, 5])
    func onADayTooColdForTheClosetTasteIsSetAside(limit: Int) {
        let noCoats = Fixtures.closet.filter { $0.category != .outerwear }
        let freezing = Fixtures.context(.casual, Weather(feelsLikeC: -8))
        let generator = OutfitGenerator(beamWidth: 2)
        let plain = generator.suggest(from: noCoats, context: freezing, limit: limit)
        #expect(!plain.isEmpty)
        #expect(plain.allSatisfy { !$0.isWarmEnough }, "nothing here is warm enough for -8°")

        for color in ColorFamily.allCases {
            for preferences in [StylePreferences(avoidedColors: [color]), StylePreferences(lovedColors: [color])] {
                var stated = freezing
                stated.profile = StyleProfile(preferences: preferences)
                let suggestions = generator.suggest(from: noCoats, context: stated, limit: limit)

                #expect(suggestions.map(\.id) == plain.map(\.id), "\(preferences)")
            }
        }
    }
}
