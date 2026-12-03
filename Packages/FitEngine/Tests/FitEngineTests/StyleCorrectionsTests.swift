import Foundation
import Testing
@testable import FitEngine

/// Corrections the user makes on Your style to what FitMe learned, and what an older reaction may still change
/// afterwards.
struct StyleCorrectionsTests {
    // MARK: Corrections

    private func pairing(_ profile: StyleProfile) -> ColorPairing? {
        profile.colorPairings(on: Fixtures.startDate, minimumStrength: 0.01).liked.first
    }

    @Test func removingOnePairingLeavesTheOthersAndThePieces() throws {
        let navyWhite = Outfit(items: [makeItem("a", .bottom, ["#27324A"]), makeItem("b", .top, ["#F7F7F5"])])
        let oliveRust = Outfit(items: [makeItem("c", .bottom, ["#5A6140"]), makeItem("d", .top, ["#B5562F"])])
        var profile = StyleProfile()
        profile.record(.liked, for: navyWhite, on: Fixtures.startDate)
        profile.record(.liked, for: oliveRust, on: Fixtures.startDate)
        let learned = profile.colorPairings(on: Fixtures.startDate, minimumStrength: 0.01).liked
        let removed = try #require(learned.first { profile.shows($0, in: navyWhite) })

        profile.forget(removed, asOf: Fixtures.startDate)

        let left = profile.colorPairings(on: Fixtures.startDate, minimumStrength: 0.01).liked
        #expect(left.count == learned.count - 1)
        #expect(!left.contains { profile.shows($0, in: navyWhite) })
        #expect(left.contains { profile.shows($0, in: oliveRust) })
        #expect(profile.pairAffinity.count == 2)
    }

    /// Remove a pairing, then un-save the old ♥ it came from: the pairing must not come back as a dislike (Codex
    /// review of the plan, 2026-12-03). A ♥ given after the removal is taken back in full.
    @Test func takingBackAnOldReactionLeavesARemovedPairingAlone() throws {
        let navyWhite = Outfit(items: [makeItem("a", .bottom, ["#27324A"]), makeItem("b", .top, ["#F7F7F5"])])
        let likedOn = Fixtures.startDate
        let removedOn = likedOn.addingTimeInterval(86400)
        let likedAgainOn = removedOn.addingTimeInterval(86400)
        var profile = StyleProfile()
        profile.record(.liked, for: navyWhite, on: likedOn)
        try profile.forget(#require(pairing(profile)), asOf: removedOn)

        profile.revert(.liked, for: navyWhite, recordedOn: likedOn)
        #expect(profile.colorAffinity.isEmpty)
        #expect(profile.pairAffinity.isEmpty, "the pieces' own opinion is taken back as before")

        profile.record(.liked, for: navyWhite, on: likedAgainOn)
        profile.revert(.liked, for: navyWhite, recordedOn: likedAgainOn)
        #expect(profile.colorAffinity.isEmpty)
        #expect(profile.pairAffinity.isEmpty)
    }

    /// Forget everything, then un-save an outfit liked before that: nothing was left of the ♥ to take back, so the
    /// profile stays empty instead of learning the opposite.
    @Test func takingBackAReactionFromBeforeForgettingChangesNothing() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        let likedOn = Fixtures.startDate
        var profile = StyleProfile()
        profile.record(.liked, for: look, on: likedOn)
        profile.record(.disliked, for: look, on: likedOn)

        profile.forgetLearned(asOf: likedOn.addingTimeInterval(86400))
        profile.revert(.liked, for: look, recordedOn: likedOn)

        #expect(profile.isEmpty)
        #expect(profile.affinityScore(look.items, on: likedOn.addingTimeInterval(2 * 86400)) == 0.5)
    }

    /// Bringing an outfit back makes it eligible and clears the dislike of its own pairs, or it would stay off the
    /// list. Pairs the user likes, and other outfits' pairs, are left alone.
    @Test func bringingAnOutfitBackMakesItEligibleAndForgetsItsDislike() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        let liked = Fixtures.outfit("t07", "b04", "s03")
        let alsoHidden = Fixtures.outfit("t21", "b06", "s03")
        var profile = StyleProfile()
        profile.record(.liked, for: liked, on: Fixtures.startDate)
        profile.record(.disliked, for: look, on: Fixtures.startDate)
        profile.record(.disliked, for: alsoHidden, on: Fixtures.startDate)
        #expect(profile.rejects(look))
        let likedBefore = profile.affinityScore(liked.items, on: Fixtures.startDate)
        let otherBefore = profile.affinityScore(alsoHidden.items, on: Fixtures.startDate)

        profile.bringBack(look, asOf: Fixtures.startDate)

        #expect(!profile.rejects(look))
        #expect(profile.rejects(alsoHidden))
        #expect(Self.pairKeys(look).allSatisfy { (profile.pairAffinity[$0] ?? 0) >= 0 })
        #expect(profile.affinityScore(liked.items, on: Fixtures.startDate) == likedBefore)
        #expect(profile.affinityScore(alsoHidden.items, on: Fixtures.startDate) == otherBefore)
    }

    private static func pairKeys(_ outfit: Outfit) -> [String] {
        StyleProfile.pairs(outfit.items).map { StyleProfile.key($0, $1) }
    }

    /// A tonal pairing needs two pieces of the color, not one.
    @Test func anOutfitShowsAPairingByItsPiecesMainColors() throws {
        let greyOnGrey = Outfit(items: [makeItem("a", .top, ["#9A9A9A"]), makeItem("b", .bottom, ["#8E8E8E"])])
        let oneGrey = Outfit(items: [makeItem("a", .top, ["#9A9A9A"]), makeItem("c", .bottom, ["#27324A"])])
        var profile = StyleProfile()
        profile.record(.liked, for: greyOnGrey, on: Fixtures.startDate)
        let tonal = try #require(pairing(profile))

        #expect(tonal.first == tonal.second)
        #expect(profile.shows(tonal, in: greyOnGrey))
        #expect(!profile.shows(tonal, in: oneGrey))
    }

    // MARK: From Codex's review of the code (2026-12-03)

    /// Hide an outfit, forget everything, hide it again: an Undo left over from the first hide must not unhide the
    /// second.
    @Test func anUndoFromBeforeForgettingLeavesANewerHideInPlace() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        let hiddenOn = Fixtures.startDate
        let forgottenOn = hiddenOn.addingTimeInterval(86400)
        var profile = StyleProfile()
        profile.record(.disliked, for: look, on: hiddenOn)
        profile.forgetLearned(asOf: forgottenOn)
        profile.record(.disliked, for: look, on: forgottenOn.addingTimeInterval(86400))
        let afterSecondHide = profile

        profile.revert(.disliked, for: look, recordedOn: hiddenOn)

        #expect(profile.rejects(look))
        #expect(profile == afterSecondHide)
    }

    /// A saved outfit shares a pair of pieces with one that was hidden and brought back. Bringing it back erased
    /// what was learned about that pair, the ♥ included, so un-saving the outfit afterwards has nothing to take
    /// back and must not turn the pair into a dislike.
    @Test func unsavingAnOutfitAfterABringBackDoesNotBringTheDislikeBack() {
        let saved = Fixtures.outfit("t05", "b04", "s03")
        let hidden = Fixtures.outfit("t05", "b04", "s01")
        let day = { (n: Double) in Fixtures.startDate.addingTimeInterval(n * 86400) }
        var profile = StyleProfile()
        profile.record(.liked, for: saved, on: day(0))
        profile.record(.disliked, for: hidden, on: day(1))
        profile.record(.disliked, for: Fixtures.outfit("t05", "b04", "s02"), on: day(1))

        profile.bringBack(hidden, asOf: day(2))
        profile.revert(.liked, for: saved, recordedOn: day(0))

        #expect(Self.pairKeys(hidden).allSatisfy { (profile.pairAffinity[$0] ?? 0) >= 0 })

        // A ♥ given after the outfit came back is taken back in full, as ever.
        profile.record(.liked, for: hidden, on: day(3))
        #expect(Self.pairKeys(hidden).allSatisfy { (profile.pairAffinity[$0] ?? 0) > 0 })
        profile.revert(.liked, for: hidden, recordedOn: day(3))
        #expect(Self.pairKeys(hidden).allSatisfy { profile.pairAffinity[$0] == nil })
    }

    /// Editing a hidden piece's category (shoes filed as a bag by mistake) changes the id its outfit would get
    /// today. It comes back under the id it was hidden as.
    @Test func anOutfitComesBackUnderTheIDItWasHiddenAs() {
        let look = Fixtures.outfit("t05", "b04", "s01")
        var profile = StyleProfile()
        profile.record(.disliked, for: look, on: Fixtures.startDate)
        var refiled = look.items
        refiled[refiled.count - 1].category = .bag
        #expect(Outfit(items: refiled).id != look.id)

        profile.bringBack(hiddenAs: look.id, asOf: Fixtures.startDate)

        #expect(profile.rejectedOutfitIDs.isEmpty)
        #expect(profile.pairAffinity.isEmpty, "the dislike of every original pair goes, the re-filed shoes' too")
    }

    /// Today re-runs its suggestions when the user corrects what was learned, and only then: every correction is
    /// dated, and a reaction or its undo isn't one.
    @Test func correctionsAreDatedAndReactionsAreNot() throws {
        let look = Fixtures.outfit("t05", "b04", "s01")
        let day = { (n: Double) in Fixtures.startDate.addingTimeInterval(n * 86400) }
        var profile = StyleProfile()
        profile.record(.liked, for: Fixtures.outfit("t07", "b04", "s03"), on: day(0))
        profile.record(.disliked, for: look, on: day(0))
        profile.revert(.disliked, for: look, recordedOn: day(0))
        #expect(profile.correctedAt == nil)

        profile.record(.disliked, for: look, on: day(1))
        profile.bringBack(look, asOf: day(2))
        #expect(profile.correctedAt == day(2))

        try profile.forget(#require(pairing(profile)), asOf: day(3))
        #expect(profile.correctedAt == day(3))

        profile.forgetLearned(asOf: day(4))
        #expect(profile.correctedAt == day(4))
    }
}
