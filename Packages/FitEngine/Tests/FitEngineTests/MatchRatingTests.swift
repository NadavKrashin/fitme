import Testing
@testable import FitEngine

/// The app rates outfits in words instead of "87% match": every outfit that passes the rules scores between about 66
/// and 100, so the percentage read as high for everything and said little.
struct MatchRatingTests {
    let generator = OutfitGenerator()

    @Test func cutOffs() {
        #expect(MatchRating(score: 108) == .great) // a like can lift a score past 100
        #expect(MatchRating(score: 90) == .great)
        #expect(MatchRating(score: 89.99) == .good)
        #expect(MatchRating(score: 82) == .good)
        #expect(MatchRating(score: 81.99) == .fair)
        #expect(MatchRating(score: -4) == .fair)
    }

    @Test func aHigherScoreNeverRatesLower() {
        let ratings = stride(from: -10.0, through: 110, by: 0.25).map { MatchRating(score: $0) }
        #expect(ratings == ratings.sorted())
        #expect(Set(ratings) == Set(MatchRating.allCases))
    }

    @Test func theBestCasualOutfitOnAMildDayIsGreat() throws {
        let best = try #require(generator.suggest(from: Fixtures.closet, context: Fixtures.context(.casual)).first)
        #expect(best.rating == .great, "\(best.score)")
    }

    /// Purple, green and red are allowed together, but they shouldn't read as a good match.
    @Test func aColorClashIsFair() {
        let clash = Outfit(items: [
            makeItem("purple", .top, ["#6B2D8C"], formality: 3),
            makeItem("green", .bottom, ["#2F7D3A"], formality: 3),
            makeItem("red", .shoes, ["#C8202F"], formality: 3, warmth: 2),
        ])
        let breakdown = OutfitScorer().score(clash, context: Fixtures.context(.casual))
        let scored = ScoredOutfit(outfit: clash, breakdown: breakdown)
        #expect(scored.rating == .fair, "\(scored.score)")
    }

    /// The fixture closet's only coat for a run in freezing rain is a field jacket: the right warmth, the wrong kit.
    /// The best it can do should say so.
    @Test func theBestOfAThinChoiceIsNotGreat() throws {
        let context = Fixtures.context(.sport, Weather(feelsLikeC: -5, precipitationChance: 0.7))
        let best = try #require(generator.suggest(from: Fixtures.closet, context: context).first)
        #expect(best.rating < .great, "\(best.score)")
    }

    /// Guards the cut-offs against a scorer change that moves every score: across occasions and weather, the best
    /// suggestion should mostly rate great and almost never fair, and swap options, which people compare, should use
    /// every word.
    @Test func ratingsStayCalibratedAcrossOccasionsAndWeather() {
        var best: [MatchRating] = []
        var swaps: [MatchRating] = []
        for occasion in Occasion.allCases {
            for feelsLike in [0.0, 15, 30] {
                for rain in [0.0, 0.7] {
                    let context = Fixtures.context(occasion, Weather(feelsLikeC: feelsLike, precipitationChance: rain))
                    guard let first = generator.suggest(from: Fixtures.closet, context: context, limit: 1).first
                    else { continue }
                    best.append(first.rating)
                    for piece in first.outfit.items {
                        let options = generator.swaps(
                            replacing: piece,
                            in: first.outfit,
                            from: Fixtures.closet,
                            context: context
                        )
                        swaps += options.map(\.rating)
                    }
                }
            }
        }
        let share = { (ratings: [MatchRating], rating: MatchRating) in
            Double(ratings.count { $0 == rating }) / Double(ratings.count)
        }
        #expect(best.count == Occasion.allCases.count * 6)
        #expect(share(best, .great) >= 0.6, "\(best)")
        #expect(share(best, .fair) <= 0.05, "\(best)")
        for rating in MatchRating.allCases {
            #expect(share(swaps, rating) >= 0.05, "\(rating): \(share(swaps, rating))")
        }
    }
}
