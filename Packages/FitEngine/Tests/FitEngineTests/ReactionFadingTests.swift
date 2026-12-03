import Foundation
import Testing
@testable import FitEngine

/// Reactions fade: what you liked last week counts more than what you liked last year. Each reaction loses half its
/// weight every `StyleProfile.halfLife`. Rejected outfits (✕) stay rejected.
struct ReactionFadingTests {
    private let outfit = Fixtures.outfit("t05", "b04", "s01")
    private let other = Fixtures.outfit("t07", "b06", "s03")
    private let start = Fixtures.startDate
    private let halfLife = StyleProfile.halfLife

    private func lift(_ profile: StyleProfile, _ outfit: Outfit, on date: Date) -> Double {
        profile.affinityScore(outfit.coreItems, on: date) - 0.5
    }

    @Test func aLikeCountsHalfAfterAHalfLife() {
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        let fresh = lift(profile, outfit, on: start)

        #expect(fresh > 0)
        #expect(isClose(lift(profile, outfit, on: start.addingTimeInterval(halfLife)), fresh / 2))
        #expect(lift(profile, outfit, on: start.addingTimeInterval(365 * 86400)) < fresh / 10)
    }

    /// The same like, seen on the same day, counts the same whether or not other reactions came in between.
    @Test func fadingDoesNotDependOnWhenOtherReactionsHappen() {
        let later = start.addingTimeInterval(200 * 86400)
        var quiet = StyleProfile()
        quiet.record(.liked, for: outfit, on: start)
        var busy = quiet
        busy.record(.wore, for: other, on: start.addingTimeInterval(40 * 86400))
        busy.record(.liked, for: other, on: start.addingTimeInterval(130 * 86400))

        #expect(isClose(lift(busy, outfit, on: later), lift(quiet, outfit, on: later), tolerance: 1e-9))
    }

    /// A like, then a dislike of the same outfit a half-life later: half the like is left against all of the dislike.
    @Test func aNewReactionOutweighsAnOldOne() {
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        let fresh = lift(profile, outfit, on: start)
        let later = start.addingTimeInterval(halfLife)
        profile.record(.disliked, for: outfit, on: later)

        let now = lift(profile, outfit, on: later)
        #expect(isClose(now, -fresh / 2), "\(now) vs \(fresh)")
    }

    /// Undoing a reaction takes back what's left of it, not a fresh one: un-saving an outfit liked months ago leaves
    /// the rest of what was learned as it was.
    @Test func undoingAnOldReactionTakesBackWhatIsLeftOfIt() {
        let later = start.addingTimeInterval(halfLife)
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        profile.record(.liked, for: other, on: later)
        profile.revert(.liked, for: outfit, recordedOn: start)

        var onlyOther = StyleProfile()
        onlyOther.record(.liked, for: other, on: later)
        #expect(isClose(lift(profile, outfit, on: later), lift(onlyOther, outfit, on: later), tolerance: 1e-9))
        #expect(isClose(lift(profile, other, on: later), lift(onlyOther, other, on: later), tolerance: 1e-9))
    }

    /// A wear logged for an earlier day counts as if it had been logged that day.
    @Test func aBackdatedReactionHasAlreadyFaded() {
        let later = start.addingTimeInterval(halfLife)
        var profile = StyleProfile()
        profile.record(.liked, for: other, on: later)
        profile.record(.wore, for: outfit, on: start)

        var onTime = StyleProfile()
        onTime.record(.wore, for: outfit, on: start)
        onTime.record(.liked, for: other, on: later)
        #expect(isClose(lift(profile, outfit, on: later), lift(onTime, outfit, on: later), tolerance: 1e-9))
    }

    @Test func rejectedOutfitsStayRejected() {
        var profile = StyleProfile()
        profile.record(.disliked, for: outfit, on: start)
        profile.record(.liked, for: other, on: start.addingTimeInterval(3 * 365 * 86400))
        #expect(profile.rejects(outfit))
    }

    @Test func learnedColorPairingsFadeToo() {
        var profile = StyleProfile()
        for _ in 0 ..< 4 {
            profile.record(.liked, for: outfit, on: start)
        }
        #expect(!profile.colorPairings(on: start).liked.isEmpty)
        #expect(profile.colorPairings(on: start.addingTimeInterval(2 * 365 * 86400)).liked.isEmpty)
    }

    /// Profiles saved before reactions faded have no date: they count in full until the app gives them one
    /// (`StyleProfileRecord` starts them from when they were last saved).
    @Test func profilesSavedBeforeFadingCountInFull() throws {
        let json = #"{"pairAffinity":{"b04|t05":0.25},"colorAffinity":{},"rejectedOutfitIDs":[]}"#
        let profile = try JSONDecoder().decode(StyleProfile.self, from: Data(json.utf8))

        #expect(profile.learnedAsOf == nil)
        let core = [Fixtures.item("t05"), Fixtures.item("b04")]
        #expect(profile.affinityScore(core, on: start) == profile.affinityScore(core, on: .distantFuture))
    }

    @Test func theDateSurvivesSaving() throws {
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        let decoded = try JSONDecoder().decode(StyleProfile.self, from: JSONEncoder().encode(profile))
        #expect(decoded == profile)
        #expect(decoded.learnedAsOf == start)
    }

    /// A pairing liked strongly as items and as colors reads the same whether or not an unrelated reaction came in
    /// since (Codex review, 2026-12-03: the sum was capped before fading on read, after fading on record).
    @Test func anUnrelatedReactionDoesNotChangeAPairingsWeight() {
        let navyTop = makeItem("navy-top", .top, ["#1F2A44"])
        let whiteTrousers = makeItem("white-trousers", .bottom, ["#F2F0EA"])
        let pair = [navyTop, whiteTrousers]
        let unrelated = Outfit(items: [
            makeItem("red-top", .top, ["#B0302A"]),
            makeItem("green-trousers", .bottom, ["#3E5B3A"]),
        ])
        let later = start.addingTimeInterval(halfLife)
        var quiet = StyleProfile(learnedAsOf: start)
        quiet.pairAffinity[StyleProfile.key(navyTop, whiteTrousers)] = 1
        quiet.colorAffinity[StyleProfile.colorKey(navyTop, whiteTrousers) ?? ""] = 0.2
        var busy = quiet
        busy.record(.wore, for: unrelated, on: later)

        #expect(isClose(busy.affinityScore(pair, on: later), quiet.affinityScore(pair, on: later), tolerance: 1e-9))
    }

    /// A like from before reactions faded counted in full until the profile got its date. Un-saving it after the
    /// upgrade takes all of it back, not the share a like from that day would have kept (Codex review, 2026-12-03).
    @Test func undoingAReactionFromBeforeFadingTakesItAllBack() {
        let likedOn = start
        let upgradedOn = start.addingTimeInterval(halfLife)
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: likedOn)
        profile.learnedAsOf = nil
        profile.dateUndatedReactions(asOf: upgradedOn)

        profile.revert(.liked, for: outfit, recordedOn: likedOn)

        #expect(profile.pairAffinity.isEmpty)
        #expect(profile.colorAffinity.isEmpty)
    }

    /// A wear logged after the upgrade for a day before it (a trip day) was added faded, so removing it takes back
    /// that faded amount, not the full one the old reactions get (Codex review, 2026-12-03).
    @Test func undoingABackdatedWearLoggedAfterTheUpgradeLeavesNoTrace() {
        let upgradedOn = start.addingTimeInterval(halfLife)
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        profile.learnedAsOf = nil
        profile.dateUndatedReactions(asOf: upgradedOn)
        let before = profile
        let tripDay = start.addingTimeInterval(halfLife / 2)
        let loggedOn = upgradedOn.addingTimeInterval(86400)

        profile.record(.wore, for: other, on: tripDay)
        profile.revert(.wore, for: other, recordedOn: tripDay, loggedOn: loggedOn)

        for key in Set(profile.pairAffinity.keys).union(before.pairAffinity.keys) {
            #expect(isClose(profile.pairAffinity[key] ?? 0, before.pairAffinity[key] ?? 0, tolerance: 1e-9), "\(key)")
        }
    }

    /// Dating a profile only applies to one saved before fading.
    @Test func datingLeavesADatedProfileAlone() {
        var profile = StyleProfile()
        profile.record(.liked, for: outfit, on: start)
        let dated = profile

        profile.dateUndatedReactions(asOf: start.addingTimeInterval(halfLife))

        #expect(profile == dated)
    }
}
