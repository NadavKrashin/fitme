import Foundation
import Testing
@testable import FitEngine

/// Found by probing the demo closet (2026-12-02): wearing the top suggestion every day put the same white sneakers on
/// 10 days out of 10, and 12 of 56 screens of five suggestions showed one pair of shoes on all five.
struct ShoeVarietyTests {
    let generator = OutfitGenerator()
    private let day: TimeInterval = 86400

    /// Shoe-care advice: leather shoes need a day to dry out between wears.
    @Test func shoesWornYesterdayRestADay() {
        let date = Fixtures.startDate
        var sneakers = Fixtures.item("s01")
        let core = [Fixtures.item("t05"), Fixtures.item("b04")]

        sneakers.lastWorn = date.addingTimeInterval(-day)
        #expect(OutfitScorer.novelty(core + [sneakers], on: date) < 1)
        sneakers.lastWorn = date.addingTimeInterval(-2 * day)
        #expect(OutfitScorer.novelty(core + [sneakers], on: date) == 1)
    }

    /// Yesterday's shoes cost the same whether the top is fresh or was worn yesterday too (Codex review, 2026-12-03:
    /// the rest multiplied the clothes' novelty, so it shrank to almost nothing when the top repeated).
    @Test func restingShoesCostTheSameWhateverElseWasWorn() {
        let date = Fixtures.startDate
        let yesterday = date.addingTimeInterval(-day)
        var sneakers = Fixtures.item("s01")
        var top = Fixtures.item("t05")
        let trousers = Fixtures.item("b04")

        func shoeCost(topWornOn: Date?) -> Double {
            top.lastWorn = topWornOn
            sneakers.lastWorn = nil
            let rested = OutfitScorer.novelty([top, trousers, sneakers], on: date)
            sneakers.lastWorn = yesterday
            return rested - OutfitScorer.novelty([top, trousers, sneakers], on: date)
        }

        #expect(shoeCost(topWornOn: nil) > 0)
        #expect(isClose(shoeCost(topWornOn: yesterday), shoeCost(topWornOn: nil), tolerance: 1e-9))
    }

    /// Wearing the top suggestion every day for ten days: the shoes take turns, as the tops do.
    @Test func wearingTheTopPickEveryDayRotatesShoes() {
        for (occasion, feelsLike) in [(Occasion.casual, 20.0), (.casual, 30), (.work, 15)] {
            var closet = Fixtures.closet
            var worn: [String] = []
            for offset in 0 ..< 10 {
                let date = Fixtures.startDate.addingTimeInterval(Double(offset) * day)
                let context = OutfitContext(occasion: occasion, weather: Weather(feelsLikeC: feelsLike), date: date)
                guard let pick = generator.suggest(from: closet, context: context, limit: 1).first,
                      let shoes = pick.outfit.shoes
                else {
                    Issue.record("no outfit on day \(offset)")
                    return
                }
                worn.append(shoes.id)
                for item in pick.outfit.items {
                    if let index = closet.firstIndex(of: item) {
                        closet[index].lastWorn = date
                    }
                }
            }
            let longestRun = worn.indices.map { start in
                worn[start...].prefix { $0 == worn[start] }.count
            }.max() ?? 0
            #expect(Set(worn).count >= 2, "\(occasion) \(feelsLike)°: \(worn)")
            #expect(longestRun <= 2, "\(occasion) \(feelsLike)°: \(worn)")
        }
    }

    /// One screen of five suggestions shows the shoes that work, not one pair five times. From 10° to 30°, where
    /// warmth doesn't decide the shoes: on a freezing day the boots are the warm pair, and may fill the screen.
    @Test func oneScreenNeverShowsOnePairMoreThanThreeTimes() {
        for occasion in [Occasion.casual, .smartCasual, .work, .date] {
            for feelsLike in [10.0, 20, 30] {
                let context = Fixtures.context(occasion, Weather(feelsLikeC: feelsLike))
                let shoes = generator.suggest(from: Fixtures.closet, context: context).compactMap(\.outfit.shoes?.id)
                let most = Dictionary(grouping: shoes, by: \.self).values.map(\.count).max() ?? 0
                #expect(most <= 3, "\(occasion) \(feelsLike)°: \(shoes)")
            }
        }
    }

    /// Variety never swaps the right shoes for the wrong ones: on a run or a hike the right shoes are the only ones,
    /// and the cap leaves the screen alone. Found by probing: a cap that only compared scores put hiking boots on two
    /// of five suggestions for a run, and running shoes on hikes.
    @Test func activitiesKeepTheirShoes() {
        for occasion in [Occasion.sport, .hike] {
            for feelsLike in [0.0, 5, 10, 20, 30] {
                let context = Fixtures.context(occasion, Weather(feelsLikeC: feelsLike))
                let candidates = generator.build(from: Fixtures.closet, context: context, mustInclude: nil, beam: 60)
                let capped = OutfitGenerator.diversified(candidates, limit: 5)
                let uncapped = OutfitGenerator.diversified(candidates, limit: 5, maxPerShoes: .max)
                #expect(capped.map(\.id) == uncapped.map(\.id), "\(occasion) \(feelsLike)°")
            }
        }
    }
}
