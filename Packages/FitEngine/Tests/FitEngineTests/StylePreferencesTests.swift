import Foundation
import Testing
@testable import FitEngine

/// What the user told FitMe about their taste, as opposed to what it learned.
struct StylePreferencesTests {
    @Test func preferencesAreNotLearnedTaste() {
        var profile = StyleProfile(preferences: StylePreferences(lovedColors: [.navy], styles: [.minimal]))
        #expect(profile.isEmpty, "nothing was learned yet")

        profile.record(.liked, for: Fixtures.outfit("t05", "b04", "s01"), on: Fixtures.startDate)
        profile.forgetLearned(asOf: Fixtures.startDate)

        #expect(profile.isEmpty)
        #expect(profile.preferences.lovedColors == [.navy])
        #expect(profile.preferences.styles == [.minimal])
    }

    /// Profiles are stored as JSON: one saved before preferences existed still opens, with none set.
    @Test func aProfileSavedBeforePreferencesStillDecodes() throws {
        let saved = #"{"pairAffinity":{"b04|t05":0.25},"colorAffinity":{},"rejectedOutfitIDs":["t05+b04+s01"],"#
            + #""temperatureFeel":-1}"#

        let profile = try JSONDecoder().decode(StyleProfile.self, from: Data(saved.utf8))

        #expect(profile.preferences == StylePreferences())
        #expect(profile.preferences.isEmpty)
        #expect(profile.forgottenBefore == nil)
        #expect(profile.colorPairingsForgottenAt.isEmpty)
        #expect(profile.pairsForgottenAt.isEmpty)
        #expect(profile.rejectedOutfitIDs == ["t05+b04+s01"])
        #expect(profile.temperatureFeel == .runsCold)
    }

    @Test func everythingTheUserSetSurvivesARoundTrip() throws {
        var profile = StyleProfile()
        profile.preferences = StylePreferences(
            lovedColors: [.navy, .olive],
            avoidedColors: [.yellow],
            styles: [.minimal, .classic]
        )
        profile.forgottenBefore = Fixtures.startDate
        profile.colorPairingsForgottenAt = ["beige|grey": Fixtures.startDate]
        profile.pairsForgottenAt = ["b04|t05": Fixtures.startDate]

        let decoded = try JSONDecoder().decode(StyleProfile.self, from: JSONEncoder().encode(profile))

        #expect(decoded == profile)
    }

    @Test func atMostThreeStylesAreChosen() {
        var preferences = StylePreferences()
        for style in [StyleTag.minimal, .classic, .street, .sporty] {
            preferences.toggle(style)
        }
        #expect(preferences.styles == [.minimal, .classic, .street])

        preferences.toggle(.classic)
        preferences.toggle(.sporty)
        #expect(preferences.styles == [.minimal, .street, .sporty])
        #expect(!StylePreferences.styleChoices.contains(.swim))
    }

    /// Swimwear isn't a style to lean to, by any route, so what was chosen is what is saved.
    @Test func aStyleThatIsNotAChoiceIsNeverChosen() throws {
        var preferences = StylePreferences()
        preferences.toggle(.swim)
        preferences.toggle(.minimal)

        #expect(preferences.styles == [.minimal])
        let saved = try JSONDecoder().decode(StylePreferences.self, from: JSONEncoder().encode(preferences))
        #expect(saved == preferences)
    }

    /// A color can't be both loved and avoided: the latest choice wins.
    @Test func lovingAColorStopsAvoidingIt() {
        var preferences = StylePreferences()
        preferences.set(.avoided, for: .beige)
        preferences.set(.loved, for: .beige)
        #expect(preferences.lovedColors == [.beige])
        #expect(preferences.avoidedColors.isEmpty)
        #expect(preferences.opinion(of: .beige) == .loved)

        preferences.set(.fine, for: .beige)
        #expect(preferences.isEmpty)
        #expect(preferences.opinion(of: .beige) == .fine)
    }

    // MARK: Scoring

    private let navyTop = makeItem("navy top", .top, ["#1F2A44"])
    private let beigeTrousers = makeItem("beige trousers", .bottom, ["#E3D5BC"])
    private let whiteShoes = makeItem("white shoes", .shoes, ["#F5F5F2"])

    private var outfit: [Item] {
        [navyTop, beigeTrousers, whiteShoes]
    }

    /// With nothing stated, outfits are scored and ordered exactly as before.
    @Test func withNothingStatedEveryScoreAndTheOrderAreWhatTheyWere() {
        let context = Fixtures.context(.casual)
        var stated = context
        stated.profile = StyleProfile()

        let before = OutfitGenerator().suggest(from: Fixtures.closet, context: context, limit: 5)
        let after = OutfitGenerator().suggest(from: Fixtures.closet, context: stated, limit: 5)

        #expect(after.map(\.id) == before.map(\.id))
        for suggestion in after {
            #expect(suggestion.breakdown.preference == 0.5)
            #expect(suggestion.rankScore == suggestion.score)
        }
        #expect(StylePreferences().score(outfit) == 0.5)
    }

    /// What you say reorders outfits. It doesn't change how good a match one is, which is what the rating shows and
    /// what a trip requires of an outfit (Codex review of the plan, 2026-12-03).
    @Test func statedTasteMovesTheRankingAndNeverTheScore() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        let context = Fixtures.context(.casual)
        let neutral = OutfitScorer().score(look, context: context)
        var avoiding = context
        avoiding.profile = StyleProfile(preferences: StylePreferences(avoidedColors: Set(ColorFamily.allCases)))

        let lowered = OutfitScorer().score(look, context: avoiding)

        #expect(lowered.total == neutral.total)
        #expect(lowered.ranked < neutral.ranked)
        #expect(neutral.ranked - lowered.ranked <= ScoreWeights().statedPoints + 1e-9)
        #expect(MatchRating(score: lowered.total) == MatchRating(score: neutral.total))
    }

    @Test func aLovedColorLiftsAndAnAvoidedOneLowersMore() {
        let lovesNavy = StylePreferences(lovedColors: [.navy]).score(outfit)
        let avoidsBeige = StylePreferences(avoidedColors: [.beige]).score(outfit)

        #expect(lovesNavy > 0.5)
        #expect(avoidsBeige < 0.5)
        #expect(0.5 - avoidsBeige > lovesNavy - 0.5)
        #expect(StylePreferences(lovedColors: [.navy], avoidedColors: [.beige]).score(outfit) < 0.5)
        #expect(StylePreferences(lovedColors: [.red]).score(outfit) == 0.5)
    }

    /// Nadav's answer (2026-12-03): an outfit with a color you avoid can still show near the top when the rest of it
    /// is what you like. Black trousers under a loved navy shirt, all in a chosen style, cost the outfit under a
    /// point of the six; the same trousers with nothing liked cost most of them.
    @Test func anOutfitWithAnAvoidedColorCanStillRankWellWhenTheRestIsLiked() {
        let taste = StylePreferences(lovedColors: [.navy], avoidedColors: [.black], styles: [.classic])
        let piece = { (id: String, category: ItemCategory, hex: String, styles: Set<StyleTag>) -> Item in
            var item = makeItem(id, category, [hex], formality: 2, warmth: 2)
            item.styleTags = styles
            return item
        }
        let liked = [
            piece("navy shirt", .top, "#1F2A44", [.classic]),
            piece("black trousers", .bottom, "#1A1A1A", [.classic]),
            piece("brown shoes", .shoes, "#5C3B26", [.classic]),
        ]
        let unliked = [
            piece("white shirt", .top, "#F5F5F2", []),
            piece("black trousers", .bottom, "#1A1A1A", []),
            piece("brown shoes", .shoes, "#5C3B26", []),
        ]
        let points = { (clothes: [Item]) in (2 * taste.score(clothes) - 1) * ScoreWeights().statedPoints }

        #expect(points(liked) < 0, "the avoided trousers still count")
        #expect(points(liked) > -1)
        #expect(points(unliked) < -3)
    }

    /// An avoided shirt costs the same under a coat as on its own, and more than avoided shoes.
    @Test func anAvoidedColorCountsByItsMostVisiblePieceAndIsNotDiluted() {
        let avoidsNavy = StylePreferences(avoidedColors: [.navy])
        let coat = makeItem("grey coat", .outerwear, ["#9A9A9A"])
        let cardigan = makeItem("grey cardigan", .midLayer, ["#9A9A9A"])

        #expect(avoidsNavy.score(outfit + [coat, cardigan]) == avoidsNavy.score(outfit))
        #expect(avoidsNavy.score(outfit) < StylePreferences(avoidedColors: [.white]).score(outfit))
        #expect(avoidsNavy.score(outfit) < StylePreferences(avoidedColors: [.beige]).score(outfit))
    }

    /// Choosing styles as well doesn't weaken what was said about colors.
    @Test func eachPartHasItsOwnShare() {
        let avoidsBeige = StylePreferences(avoidedColors: [.beige])
        let withStyles = StylePreferences(avoidedColors: [.beige], styles: [.minimal])

        #expect(withStyles.score(outfit) == avoidsBeige.score(outfit), "none of these pieces is tagged")
    }

    @Test func aChosenStyleLiftsThePiecesThatCarryIt() {
        var minimal = navyTop
        minimal.styleTags = [.minimal]
        var street = beigeTrousers
        street.styleTags = [.street]
        let leansMinimal = StylePreferences(styles: [.minimal])

        #expect(leansMinimal.score([minimal, street, whiteShoes]) > 0.5)
        #expect(leansMinimal.score([minimal, minimal, whiteShoes]) > leansMinimal.score([minimal, street, whiteShoes]))
        #expect(leansMinimal.score([street, whiteShoes]) == 0.5, "nothing is taken away for other styles")
    }

    /// Avoiding the color most worn in today's five thins it out of them, and five outfits still come back.
    @Test func avoidingAColorThinsItOutOfTheSuggestionsWithoutRemovingOutfits() {
        let generator = OutfitGenerator()
        var context = Fixtures.context(.casual)
        let before = generator.suggest(from: Fixtures.closet, context: context, limit: 5)
        let tops = before.compactMap { ($0.outfit.top ?? $0.outfit.onePiece)?.primaryColor?.family }
        let counts = Dictionary(grouping: tops, by: \.self).mapValues(\.count)
        let common = counts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .white
        let wearing = { (outfits: [ScoredOutfit]) in
            outfits.count { ($0.outfit.top ?? $0.outfit.onePiece)?.primaryColor?.family == common }
        }

        context.profile = StyleProfile(preferences: StylePreferences(avoidedColors: [common]))
        let after = generator.suggest(from: Fixtures.closet, context: context, limit: 5)

        #expect(after.count == 5)
        #expect(wearing(after) < wearing(before), "\(common) tops: \(wearing(before)) → \(wearing(after))")
    }

    /// A closet of nothing but the avoided color still gets dressed: a preference is never a filter.
    @Test func anAvoidedColorIsStillWornWhenThereIsNothingElse() {
        let closet = [
            makeItem("tee", .top, ["#E3D5BC"], warmth: 2), makeItem("chinos", .bottom, ["#E3D5BC"], warmth: 2),
            makeItem("shoes", .shoes, ["#E3D5BC"], warmth: 2),
        ]
        var context = Fixtures.context(.casual)
        context.profile = StyleProfile(preferences: StylePreferences(avoidedColors: [.beige]))

        #expect(!OutfitGenerator().suggest(from: closet, context: context).isEmpty)
    }

    /// A trip is packed from the same outfits whatever was stated: an avoided color never leaves a day undressed.
    @Test func statedTasteNeverLeavesATripDayUndressed() {
        let trip = Fixtures.days(4, weather: Weather(feelsLikeC: 18), occasions: [.casual])
        let avoidsEverything = StyleProfile(preferences: StylePreferences(avoidedColors: Set(ColorFamily.allCases)))

        let plain = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let avoiding = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip, profile: avoidsEverything)

        #expect(avoiding.uncovered.isEmpty)
        #expect(avoiding.outfitCount > 0)
        #expect(avoiding.uncovered.count == plain.uncovered.count)
    }

    // MARK: What you said and what was learned

    /// A ♥ on a navy-and-white outfit lifts other navy-and-white outfits. Say you avoid navy, and that learned
    /// liking no longer counts; a learned dislike still would (Codex review of the plan, 2026-12-03).
    @Test func anAvoidedColorGetsNoCreditFromALearnedLiking() {
        let liked = [makeItem("navy chinos", .bottom, ["#27324A"]), makeItem("white shirt", .top, ["#F7F7F5"])]
        let other = [makeItem("navy jeans", .bottom, ["#1F2A44"]), makeItem("white tee", .top, ["#F5F5F2"])]
        var profile = StyleProfile()
        profile.record(.liked, for: Outfit(items: liked), on: Fixtures.startDate)
        #expect(profile.affinityScore(other, on: Fixtures.startDate) > 0.5)

        let learned = profile.affinityScore(other, on: Fixtures.startDate)
        #expect(learned > 0.5)

        profile.preferences.set(.avoided, for: .navy)

        let ordered = { (pieces: [Item]) in
            profile.affinityScore(pieces, on: Fixtures.startDate, heedingAvoidedColors: true)
        }
        #expect(ordered(other) == 0.5)
        #expect(ordered(liked) > 0.5, "the liked pieces themselves keep it")
        #expect(profile.affinityScore(other, on: Fixtures.startDate) == learned, "the match is judged as before")
    }

    /// Preferences built or decoded whole hold what the chips hold: a color is loved or avoided, never both, and at
    /// most three styles (Codex review of the code, 2026-12-03).
    @Test func preferencesKeepTheirLimitsHoweverTheyAreMade() throws {
        let built = StylePreferences(
            lovedColors: [.navy],
            avoidedColors: [.navy, .yellow],
            styles: [.minimal, .classic, .street, .sporty, .swim]
        )
        #expect(built.opinion(of: .navy) == .loved)
        #expect(built.avoidedColors == [.yellow])
        #expect(built.styles == [.minimal, .classic, .street])

        let saved = #"{"lovedColors":["navy"],"avoidedColors":["navy"],"styles":["edgy","boho","preppy","sporty"]}"#
        let decoded = try JSONDecoder().decode(StylePreferences.self, from: Data(saved.utf8))
        #expect(decoded.avoidedColors.isEmpty)
        #expect(decoded.styles.count == StylePreferences.maxStyles)
    }

    /// Avoiding a color FitMe learned you like moves outfits in it down the order, and by more than the stated
    /// share alone; their match is what it was, so a rating or a trip's requirement can't change (Codex review of
    /// the code, 2026-12-03).
    @Test func avoidingAColorYouWereSeenToLikeStillLeavesTheScoreAlone() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        var profile = StyleProfile()
        for _ in 0 ..< 4 {
            profile.record(.liked, for: Fixtures.outfit("t05", "b04", "s03"), on: Fixtures.startDate)
        }
        var context = Fixtures.context(.casual)
        context.profile = profile
        let before = OutfitScorer().score(look, context: context)
        let colors = Set(look.items.compactMap { $0.primaryColor?.family })

        let avoiding = StylePreferences(avoidedColors: colors)
        context.profile?.preferences = avoiding
        let after = OutfitScorer().score(look, context: context)
        context.profile = StyleProfile(preferences: avoiding)
        let statedAlone = OutfitScorer().score(look, context: Fixtures.context(.casual)).ranked
            - OutfitScorer().score(look, context: context).ranked

        #expect(after.total == before.total)
        #expect(after.affinity == before.affinity)
        #expect(before.ranked - after.ranked > statedAlone + 0.1, "the learned liking of these colors is set aside")
    }

    /// A trip's search for outfits is the same whatever was stated: with a beam this narrow, ordering the partial
    /// outfits by taste would keep different ones, and could drop the only outfit good enough for a day (Codex
    /// review of the code, 2026-12-03).
    @Test func statedTasteDoesNotChangeWhichOutfitsASearchFinds() {
        let generator = OutfitGenerator(beamWidth: 4)
        let context = Fixtures.context(.casual)
        var stated = context
        stated.profile = StyleProfile(
            preferences: StylePreferences(lovedColors: [.olive], avoidedColors: [.white, .navy])
        )

        let plain = generator.build(from: Fixtures.closet, context: context, mustInclude: nil, beam: 4)
        let tasteful = generator.build(from: Fixtures.closet, context: stated, mustInclude: nil, beam: 4)

        #expect(Set(tasteful.map(\.id)) == Set(plain.map(\.id)))
        #expect(tasteful.map(\.id) != plain.map(\.id), "the order is where taste shows")
    }
}
