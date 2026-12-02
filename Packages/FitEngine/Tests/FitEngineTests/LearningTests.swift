import Foundation
import Testing
@testable import FitEngine

struct LearningTests {
    let generator = OutfitGenerator()

    /// One ✕ should be enough: the rejected outfit doesn't come back in the next day's suggestions.
    @Test func dislikedSuggestionDropsOutOfTheTopFive() throws {
        var context = Fixtures.context(.casual)
        let before = generator.suggest(from: Fixtures.closet, context: context, limit: 5)
        let rejected = try #require(before.first)

        var profile = StyleProfile()
        profile.record(.disliked, for: rejected.outfit, on: Fixtures.startDate)
        context.profile = profile
        let after = generator.suggest(from: Fixtures.closet, context: context, limit: 5)

        #expect(!after.contains(rejected))
    }

    /// One ♥ on an outfit just outside the suggestions brings that look in (possibly with a layer over it, since
    /// suggestions keep one outfit per top).
    @Test func likedOutfitMovesIntoTheTopFive() throws {
        var context = Fixtures.context(.casual)
        let ranked = generator.suggest(from: Fixtures.closet, context: context, limit: 10)
        let liked = try #require(ranked.last)

        var profile = StyleProfile()
        profile.record(.liked, for: liked.outfit, on: Fixtures.startDate)
        context.profile = profile
        let after = generator.suggest(from: Fixtures.closet, context: context, limit: 5)

        let likedItems = Set(liked.outfit.items)
        #expect(after.contains { likedItems.isSubset(of: $0.outfit.items) })
    }

    /// Liking navy with white lifts other navy-and-white outfits a little, even with none of the same pieces.
    @Test func colorPairingsGeneralizeToOtherPieces() {
        let liked = [makeItem("navy chinos", .bottom, ["#27324A"]), makeItem("white shirt", .top, ["#F7F7F5"])]
        let other = [makeItem("navy jeans", .bottom, ["#1F2A44"]), makeItem("white tee", .top, ["#F5F5F2"])]
        let unrelated = [makeItem("olive cargo", .bottom, ["#5A6140"]), makeItem("rust polo", .top, ["#B5562F"])]

        var profile = StyleProfile()
        profile.record(.liked, for: Outfit(items: liked), on: Fixtures.startDate)

        #expect(profile.affinityScore(other, on: Fixtures.startDate) > 0.5)
        let date = Fixtures.startDate
        #expect(profile.affinityScore(other, on: date) < profile.affinityScore(liked, on: date))
        #expect(profile.affinityScore(unrelated, on: Fixtures.startDate) == 0.5)
    }

    @Test func learningMovesTheScoreByAtMostItsPoints() {
        let outfit = Fixtures.outfit("t05", "b04", "s01")
        var context = Fixtures.context(.casual)
        let neutral = OutfitScorer().score(outfit, context: context).total

        var profile = StyleProfile()
        for _ in 0 ..< 10 {
            profile.record(.disliked, for: outfit, on: Fixtures.startDate)
        }
        context.profile = profile
        let disliked = OutfitScorer().score(outfit, context: context).total

        #expect(neutral - disliked > 7)
        #expect(neutral - disliked <= ScoreWeights().learnedPoints)
    }

    @Test func anEmptyProfileChangesNothing() {
        let outfit = Fixtures.outfit("t05", "b04", "s01")
        var context = Fixtures.context(.casual)
        let withoutProfile = OutfitScorer().score(outfit, context: context).total
        context.profile = StyleProfile()
        #expect(OutfitScorer().score(outfit, context: context).total == withoutProfile)
    }

    @Test func undoingEveryReactionLeavesAnEmptyProfile() {
        let outfit = Fixtures.outfit("t05", "b04", "s01")
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: Fixtures.startDate)
        profile.record(.wore, for: outfit, on: Fixtures.startDate)
        profile.revert(.wore, for: outfit, recordedOn: Fixtures.startDate)
        profile.revert(.liked, for: outfit, recordedOn: Fixtures.startDate)
        #expect(profile.isEmpty)
    }

    @Test func colorPairingsListWhatWasLearned() {
        let navyWhite = Outfit(items: [makeItem("b", .bottom, ["#27324A"]), makeItem("t", .top, ["#F7F7F5"])])
        let oliveRust = Outfit(items: [makeItem("c", .bottom, ["#5A6140"]), makeItem("p", .top, ["#B5562F"])])
        var profile = StyleProfile()
        for _ in 0 ..< 3 {
            profile.record(.liked, for: navyWhite, on: Fixtures.startDate)
            profile.record(.disliked, for: oliveRust, on: Fixtures.startDate)
        }

        let pairings = profile.colorPairings(on: Fixtures.startDate)

        #expect(pairings.liked.map(\.id) == ["navy|white"])
        #expect(pairings.disliked.map(\.id) == ["olive|red"])
    }

    /// Profiles stored before color learning existed must still load, or the user's history would reset.
    @Test func decodesAProfileSavedBeforeColorLearning() throws {
        let old = Data(#"{"pairAffinity":{"a|b":0.4}}"#.utf8)
        let profile = try JSONDecoder().decode(StyleProfile.self, from: old)
        #expect(profile.pairAffinity == ["a|b": 0.4])
        #expect(profile.colorAffinity.isEmpty)
        #expect(profile.rejectedOutfitIDs.isEmpty)
    }
}

struct ColorFamilyTests {
    @Test(arguments: [
        ("#1A1A1A", ColorFamily.black), ("#F7F7F5", .white), ("#6E6E70", .charcoal), ("#9A9A9A", .grey),
        ("#27324A", .navy), ("#8FA9C7", .denim), ("#C8B48F", .khaki), ("#6B4226", .brown),
        ("#5A6140", .olive), ("#B5562F", .red), ("#2E6B4F", .green),
    ])
    func classifiesClosetColors(hex: String, expected: ColorFamily) {
        #expect(ItemColor(hex: hex).family == expected)
    }
}

/// Rotation, after closet-rotation advice: don't wear the same shirt two days running, trousers can come back after a
/// day, and shoes and jackets repeat freely.
struct RotationTests {
    private let context = Fixtures.context(.casual, Weather(feelsLikeC: 20))
    private var yesterday: Date {
        Fixtures.startDate.addingTimeInterval(-86400)
    }

    private func wornYesterday(_ ids: Set<String>) -> [Item] {
        Fixtures.closet.map { item in
            var item = item
            if ids.contains(item.id) {
                item.lastWorn = yesterday
            }
            return item
        }
    }

    @Test func yesterdaysTopStepsBack() throws {
        let before = try #require(OutfitGenerator().suggest(from: Fixtures.closet, context: context).first)
        let top = try #require(before.outfit.top ?? before.outfit.onePiece)
        let after = OutfitGenerator().suggest(from: wornYesterday([top.id]), context: context)

        #expect(after.first?.outfit.contains(top) == false, "\(after.first?.id ?? "-")")
        let rescored = OutfitScorer().score(Outfit(items: before.outfit.items.map { item in
            wornYesterday([top.id]).first { $0.id == item.id } ?? item
        }), context: context)
        #expect(before.score - rescored.total >= 5)
    }

    /// Shoes rest a day between wears, but repeating them is a smaller thing than repeating the top (which costs 5+).
    /// Until 2026-12-02 yesterday's shoes cost nothing, and the same sneakers were the top pick ten days running.
    @Test func yesterdaysShoesStepBackLessThanYesterdaysTop() throws {
        let before = try #require(OutfitGenerator().suggest(from: Fixtures.closet, context: context).first)
        let shoes = try #require(before.outfit.shoes)
        let rescored = OutfitScorer().score(Outfit(items: before.outfit.items.map { item in
            wornYesterday([shoes.id]).first { $0.id == item.id } ?? item
        }), context: context)
        let cost = before.score - rescored.total
        #expect(cost > 1 && cost < 5, "\(cost)")
    }
}

/// Reactions should tilt the suggestions, not take them over. Scores of good outfits sit within a few points of each
/// other, so a reaction that spreads to every outfit sharing two of its pieces decides the whole feed (found by
/// probing the demo closet, 2026-12-02).
struct LearningReachTests {
    private let generator = OutfitGenerator()

    private func ranked(_ profile: StyleProfile? = nil) -> [ScoredOutfit] {
        var context = Fixtures.context(.casual, Weather(feelsLikeC: 20))
        context.profile = profile
        return generator.build(from: Fixtures.closet, context: context, mustInclude: nil, beam: generator.beamWidth)
    }

    private func sharingBottomAndShoes(with outfit: Outfit, in list: [ScoredOutfit]) -> Int {
        list.prefix(10).count { other in
            other.outfit.id != outfit.id && other.outfit.bottom == outfit.bottom && other.outfit.shoes == outfit.shoes
        }
    }

    /// ✕ is about that outfit: it never comes back, until the reaction is undone.
    @Test func aRejectedOutfitNeverComesBack() throws {
        let rejected = try #require(ranked().first).outfit
        var profile = StyleProfile()
        profile.record(.disliked, for: rejected, on: Fixtures.startDate)

        #expect(!ranked(profile).contains { $0.outfit.id == rejected.id })

        profile.revert(.disliked, for: rejected, recordedOn: Fixtures.startDate)
        #expect(ranked(profile).first?.outfit.id == rejected.id)
    }

    /// Rejecting one outfit mustn't bury the staples in it: other outfits with the same trousers and shoes stay.
    @Test func aDislikeKeepsItsPiecesInPlay() throws {
        let before = ranked()
        let rejected = try #require(before.first).outfit
        let staying = sharingBottomAndShoes(with: rejected, in: before)
        try #require(staying >= 2, "the fixture's top outfit should share its trousers and shoes with others")
        var profile = StyleProfile()
        profile.record(.disliked, for: rejected, on: Fixtures.startDate)

        #expect(sharingBottomAndShoes(with: rejected, in: ranked(profile)) >= staying - 1)
    }

    /// One ♥ brings that look into the suggestions.
    @Test func aLikeLiftsItsLook() throws {
        let liked = try #require(ranked().dropFirst(15).first { $0.outfit.items.count == 3 }).outfit
        var profile = StyleProfile()
        profile.record(.liked, for: liked, on: Fixtures.startDate)

        let rank = try #require(ranked(profile).firstIndex { $0.outfit.id == liked.id })
        #expect(rank < 5)
    }

    /// An outfit that shares one pair of pieces with a liked one gets that pair's share of its lift, a third here,
    /// not most of it. (Each pair has its own color pairing, so color learning doesn't count twice.)
    @Test func aLikeLiftsOutfitsNearItOnlyALittle() {
        let chinos = makeItem("navy chinos", .bottom, ["#27324A"])
        let loafers = makeItem("brown loafers", .shoes, ["#6B4226"])
        let liked = Outfit(items: [makeItem("white shirt", .top, ["#F7F7F5"]), chinos, loafers])
        let near = Outfit(items: [makeItem("olive tee", .top, ["#5A6140"]), chinos, loafers])
        var profile = StyleProfile()
        profile.record(.liked, for: liked, on: Fixtures.startDate)

        let likedLift = profile.affinityScore(liked.coreItems, on: Fixtures.startDate) - 0.5
        let nearLift = profile.affinityScore(near.coreItems, on: Fixtures.startDate) - 0.5
        #expect(nearLift > 0)
        #expect(nearLift <= likedLift / 3 + 1e-9, "\(nearLift) vs \(likedLift)")
    }

    /// An outfit of five pieces has ten pairs to like, a plain one three: the same ♥ should count the same.
    @Test func aLikeCountsTheSameForBigAndSmallOutfits() {
        let small = Fixtures.outfit("t05", "b04", "s01")
        let big = Fixtures.outfit("t05", "b04", "s01", "m01", "o01")
        var smallProfile = StyleProfile()
        smallProfile.record(.liked, for: small, on: Fixtures.startDate)
        var bigProfile = StyleProfile()
        bigProfile.record(.liked, for: big, on: Fixtures.startDate)

        let smallScore = smallProfile.affinityScore(small.coreItems, on: Fixtures.startDate)
        let bigScore = bigProfile.affinityScore(big.coreItems, on: Fixtures.startDate)
        #expect(isClose(smallScore, bigScore, tolerance: 0.05), "\(smallScore) vs \(bigScore)")
    }
}
