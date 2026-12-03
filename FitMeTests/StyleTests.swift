import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// Your style: what the screen shows, and that its edits persist and reach Today.
@MainActor
struct StyleTests {
    let container = try! Persistence.makeInMemoryContainer()
    let closet = try! DemoCloset.items()

    private var itemsByID: [String: Item] {
        Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
    }

    private func outfit(_ ids: String...) -> Outfit {
        Outfit(items: ids.compactMap { itemsByID[$0] })
    }

    // MARK: What the screen shows

    /// The number on a color chip: clothes and shoes whose main color is that family, by the app's own families.
    @Test func aColorChipCountsThePiecesItAppliesTo() {
        let counts = StyleSummary.pieceCounts(in: closet)
        let clothes = closet.filter(\.category.isCore)

        #expect(counts.values.reduce(0, +) == clothes.count)
        #expect(counts[.navy] == clothes.count { $0.primaryColor?.family == .navy })
        #expect((counts[.navy] ?? 0) > 0)
        #expect(counts[.purple] == nil)
    }

    @Test func examplesAreTheUsersOutfitsInAPairingsColorsEachOnce() throws {
        let liked = outfit("t07", "b04", "s03")
        var profile = StyleProfile()
        profile.record(.liked, for: liked, on: TripFixtures.now)
        let pairing = try #require(profile.colorPairings(on: TripFixtures.now, minimumStrength: 0.01).liked.first)
        let other = try #require(closet.first { item in
            item.category == .top && !profile.shows(pairing, in: Outfit(items: [item] + liked.items.dropFirst()))
        })
        let lists = [liked.items.map(\.id), ["gone", "b04"], liked.items.map(\.id), [other.id, "b02", "s01"]]

        let examples = StyleSummary.outfits(showing: pairing, profile: profile, among: lists, itemsByID: itemsByID)

        #expect(examples.map(\.id) == [liked.id])
        #expect(examples.allSatisfy { profile.shows(pairing, in: $0) })
    }

    @Test func aHiddenOutfitIsListedOnlyWhileEveryPieceIsStillOwned() {
        var profile = StyleProfile()
        profile.record(.disliked, for: outfit("t07", "b04", "s03"), on: TripFixtures.now)
        profile.rejectedOutfitIDs.insert("t05+deleted+s01")

        let hidden = StyleSummary.hiddenOutfits(profile, itemsByID: itemsByID)

        #expect(hidden.map(\.id) == ["t07+b04+s03"])
    }

    @Test func theSummaryLineSaysWhatIsSetAndLearned() {
        var profile = StyleProfile()
        #expect(StyleSummary.line(for: profile, hiddenCount: 0)
            == "Tell FitMe the colors you love and avoid, and see what it learned.")

        profile.preferences = StylePreferences(lovedColors: [.navy, .olive], avoidedColors: [.yellow])
        #expect(StyleSummary.line(for: profile, hiddenCount: 1) == "2 colors you love, 1 you avoid · 1 hidden outfit")

        profile.preferences = StylePreferences(avoidedColors: [.yellow], styles: [.minimal, .classic])
        #expect(StyleSummary.line(for: profile, hiddenCount: 0) == "1 color you avoid · classic, minimal")
    }

    @Test func theLearnedLineCountsPairingsInWords() {
        var profile = StyleProfile()
        profile.record(.liked, for: outfit("t07", "b04", "s03"), on: TripFixtures.now)

        #expect(StyleView.learnedLine(profile, pairings: 0)
            == "From your reactions to 3 pairings of pieces. No color pairing stands out yet.")
        #expect(StyleView.learnedLine(profile, pairings: 2).hasSuffix("2 color pairings stand out."))
    }

    // MARK: Edits

    @Test func removingAPairingAndBringingAnOutfitBackPersist() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let look = outfit("t07", "b04", "s03")
        recorder.record(.liked, for: look, on: TripFixtures.now)
        recorder.record(.disliked, for: outfit("t05", "b02", "s01"), on: TripFixtures.now)
        let pairing = try #require(
            recorder.profile().colorPairings(on: TripFixtures.now, minimumStrength: 0.01).liked.first
        )

        recorder.forget(pairing, on: TripFixtures.now)
        recorder.bringBack(hiddenAs: outfit("t05", "b02", "s01").id)

        let stored = recorder.profile()
        #expect(!stored.colorPairings(on: TripFixtures.now, minimumStrength: 0.01).liked
            .contains { $0.id == pairing.id })
        #expect(stored.rejectedOutfitIDs.isEmpty)
        #expect(!stored.pairAffinity.isEmpty)
    }

    /// Forget everything, then un-save an outfit liked before: FitMe used to learn a dislike from that.
    @Test func unsavingAnOldLikeAfterForgettingLearnsNothing() {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let look = outfit("t07", "b04", "s03")
        recorder.like(look, occasion: .casual, on: Date.now.addingTimeInterval(-86400))

        recorder.resetLearning()
        recorder.unlike(look)

        #expect(recorder.profile().isEmpty)
        #expect(recorder.profile().affinityScore(look.items, on: .now) == 0.5)
    }

    // MARK: Today

    /// With the demo closet: avoiding the color most worn on top in today's five leaves fewer of them, still five
    /// outfits, and the same match ratings for the outfits that stay.
    @Test func avoidingAColorChangesTodaysFive() async throws {
        let model = makeTodayModel()
        await model.refresh(closet: closet, profile: StyleProfile())
        let before = model.suggestions
        let tops = before.compactMap { ($0.outfit.top ?? $0.outfit.onePiece)?.primaryColor?.family }
        let common = try #require(
            Dictionary(grouping: tops, by: \.self).max { ($0.value.count, $1.key.rawValue) < (
                $1.value.count,
                $0.key.rawValue
            ) }?.key
        )
        let wearing = { (outfits: [ScoredOutfit]) in
            outfits.count { ($0.outfit.top ?? $0.outfit.onePiece)?.primaryColor?.family == common }
        }

        let avoiding = StyleProfile(preferences: StylePreferences(avoidedColors: [common]))
        await model.refresh(closet: closet, profile: avoiding)

        #expect(model.suggestions.count == before.count)
        #expect(
            wearing(model.suggestions) < wearing(before),
            "\(common): \(wearing(before)) → \(wearing(model.suggestions))"
        )
        for kept in model.suggestions {
            if let same = before.first(where: { $0.id == kept.id }) {
                #expect(kept.rating == same.rating)
            }
        }
    }

    /// An outfit hidden on Today and brought back on Your style can be suggested again in the same session.
    @Test func anOutfitBroughtBackReturnsToToday() async throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let model = makeTodayModel()
        await model.refresh(closet: closet, profile: recorder.profile())
        let hidden = try #require(model.suggestions.first)

        model.dismiss(hidden, recorder: recorder)
        await model.refresh(closet: closet, profile: recorder.profile())
        #expect(!model.suggestions.contains { $0.id == hidden.id })

        recorder.bringBack(hiddenAs: hidden.id)
        model.forgetDismissals(notIn: recorder.profile().rejectedOutfitIDs)
        await model.refresh(closet: closet, profile: recorder.profile())

        #expect(model.suggestions.contains { $0.id == hidden.id })
    }

    /// A hidden outfit whose shoes were since filed as a bag is listed under the id it was hidden as, and comes back
    /// under it (Codex review, 2026-12-03).
    @Test func aHiddenOutfitWithAnEditedPieceStillComesBack() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        recorder.record(.disliked, for: outfit("t07", "b04", "s03"), on: TripFixtures.now)
        var edited = itemsByID
        edited["s03"]?.category = .bag

        let entry = try #require(StyleSummary.hiddenOutfits(recorder.profile(), itemsByID: edited).first)
        #expect(entry.id == "t07+b04+s03")
        #expect(entry.outfit.id != entry.id)

        recorder.bringBack(hiddenAs: entry.id)

        #expect(recorder.profile().rejectedOutfitIDs.isEmpty)
        #expect(recorder.profile().pairAffinity.isEmpty, "the dislike of the re-filed shoes' pairs goes too")
    }

    /// Removing a learned pairing, bringing an outfit back or forgetting everything re-runs Today's suggestions. A
    /// ♥, a ✕ or the Undo of one doesn't, so the list (and the stylist's picks) stay put after a reaction (Codex
    /// review, 2026-12-03).
    @Test func todayRefreshesAfterACorrectionAndNotAfterAReaction() throws {
        let model = makeTodayModel()
        let key = { (profile: StyleProfile) in TodayRefreshKey(model: model, closet: closet, profile: profile) }
        var profile = StyleProfile()
        profile.record(.liked, for: outfit("t07", "b04", "s03"), on: TripFixtures.now)
        let learned = key(profile)

        var reacted = profile
        reacted.record(.disliked, for: outfit("t05", "b02", "s01"), on: TripFixtures.now)
        #expect(key(reacted) == learned)
        var broughtBack = reacted
        reacted.revert(.disliked, for: outfit("t05", "b02", "s01"), recordedOn: TripFixtures.now)
        #expect(key(reacted) == learned, "an Undo is not a correction")
        broughtBack.bringBack(outfit("t05", "b02", "s01"), asOf: TripFixtures.now)
        #expect(key(broughtBack) != learned)

        var corrected = profile
        try corrected.forget(
            #require(profile.colorPairings(on: TripFixtures.now, minimumStrength: 0.01).liked.first),
            asOf: TripFixtures.now
        )
        #expect(key(corrected) != learned)

        var forgotten = profile
        forgotten.forgetLearned(asOf: TripFixtures.now)
        #expect(key(forgotten) != learned)
    }
}
