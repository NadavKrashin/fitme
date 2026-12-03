import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// "I like my clothes fitted / relaxed" on Your style: the counts it shows, the list for setting each piece's fit,
/// and what Today says about it.
@MainActor
struct FitStyleTests {
    let container = try! Persistence.makeInMemoryContainer()

    private func clothes(_ id: String, _ category: ItemCategory, _ fit: Fit, name: String? = nil) -> Item {
        Item(id: id, name: name ?? id, category: category, colors: [], formality: 2, warmth: 2, fit: fit)
    }

    /// Clothes are counted by how they're tagged, for the line under "Set the fit of your pieces"; shoes and
    /// accessories have no fit.
    @Test func fitCountsAreOfClothesOnly() {
        let pieces = [
            clothes("a", .top, .slim), clothes("b", .top, .regular), clothes("c", .bottom, .relaxed),
            clothes("d", .outerwear, .oversized), clothes("e", .shoes, .slim), clothes("f", .bag, .relaxed),
        ]
        let counts = StyleSummary.fitCounts(in: pieces)

        #expect(counts == StyleSummary.FitCounts(fitted: 1, regular: 1, relaxed: 2))
        #expect(counts.total == 4)
        #expect(counts.count(for: .relaxed) == 2)
        #expect(StyleSummary.regularLine(counts) == "1 of 4 are still marked Regular, the default")
        #expect(StyleSummary.regularLine(.init(regular: 7)) == "All 7 are marked Regular, the default")
        #expect(StyleSummary.regularLine(.init(fitted: 2, relaxed: 1)) == "Every piece has its fit set")
    }

    /// With no piece tagged the way the user likes, nothing can move up, and the screen says so instead of looking
    /// broken. It only says "changes nothing" when no piece is cut the other way either: those still move down.
    @Test func aLeaningWithNoPiecesToWorkWithSaysSo() {
        let allRegular = StyleSummary.FitCounts(fitted: 0, regular: 12, relaxed: 0)
        #expect(StyleSummary.fitHint(.relaxed, counts: allRegular)?
            .hasSuffix("this changes nothing until some are.") == true)
        #expect(StyleSummary.fitHint(nil, counts: allRegular) == nil)
        #expect(StyleSummary.fitHint(.relaxed, counts: StyleSummary.FitCounts(regular: 3, relaxed: 1)) == nil)
        #expect(StyleSummary.fitHint(.relaxed, counts: StyleSummary.FitCounts()) == nil, "an empty closet")

        let someSlim = StyleSummary.fitHint(.relaxed, counts: StyleSummary.FitCounts(fitted: 2, regular: 5))
        #expect(someSlim?.contains("tagged relaxed") == true)
        #expect(someSlim?.contains("changes nothing") == false)
        #expect(someSlim?.contains("move down") == true)
    }

    /// Today says when the fit the user likes counted for a suggestion, from what the engine reports. A card scored
    /// for another leaning than today's says nothing: right after a switch the old cards are still up.
    @Test func aSuggestionSaysWhenItsFitCountedForIt() {
        let loose = Outfit(items: [
            clothes("t", .top, .relaxed), clothes("b", .bottom, .relaxed), clothes("s", .shoes, .regular),
        ])
        var context = OutfitContext(occasion: .casual, date: TripFixtures.now)
        let plain = OutfitScorer().score(loose, context: context)
        context.profile = StyleProfile(preferences: StylePreferences(fit: .relaxed))
        let liked = OutfitScorer().score(loose, context: context)
        context.profile = StyleProfile(preferences: StylePreferences(fit: .fitted))
        let disliked = OutfitScorer().score(loose, context: context)

        #expect(StyleSummary.fitNote(for: liked, leaning: .relaxed) == "Matches the relaxed fit you like")
        #expect(StyleSummary.fitNote(for: disliked, leaning: .fitted) == nil)
        #expect(StyleSummary.fitNote(for: plain, leaning: nil) == nil)
        #expect(StyleSummary.fitNote(for: liked, leaning: .fitted) == nil, "scored before the switch to fitted")
        #expect(StyleSummary.fitNote(for: liked, leaning: nil) == nil, "the leaning was cleared")
        #expect(MatchRating(score: liked.total) == MatchRating(score: plain.total), "the match is what it was")
    }

    /// Colors are marked on the list in plain sight: a tap adds a color to it or takes it off, and a color on the
    /// other list moves over. The line above the palette and VoiceOver's hint say what the next tap does.
    @Test func aTapMarksAColorOnTheChosenList() {
        #expect(StylePreferencesEditor.opinion(after: .loved, on: .fine) == .loved)
        #expect(StylePreferencesEditor.opinion(after: .loved, on: .loved) == .fine)
        #expect(StylePreferencesEditor.opinion(after: .loved, on: .avoided) == .loved)
        #expect(StylePreferencesEditor.opinion(after: .avoided, on: .fine) == .avoided)
        #expect(StylePreferencesEditor.opinion(after: .avoided, on: .avoided) == .fine)
        #expect(StylePreferencesEditor.opinion(after: .avoided, on: .loved) == .avoided)
        #expect(StylePreferencesEditor.colorNote(.loved) == "Tap a color you love. Tap it again to clear it.")
        #expect(StylePreferencesEditor.colorNote(.avoided) == "Tap a color you avoid. Tap it again to clear it.")
        #expect(StylePreferencesEditor.tapHint(marking: .loved, on: .fine) == "Marks it as a color you love")
        #expect(StylePreferencesEditor.tapHint(marking: .avoided, on: .loved) == "Marks it as a color you avoid")
        #expect(StylePreferencesEditor.tapHint(marking: .avoided, on: .avoided) == "Clears it")
    }

    /// Styles are one row that says what's chosen, in the order they're offered, and opens the list.
    @Test func theStylesRowSaysWhatIsChosen() {
        #expect(StylePreferencesEditor.stylesLine([]) == "Choose up to 3")
        #expect(StylePreferencesEditor.stylesLine([.classic]) == "Classic")
        #expect(StylePreferencesEditor.stylesLine([.outdoor, .classic, .minimal]) == "Minimal, Classic, Outdoor")
    }

    /// In the list every style says what it means in a few plain words, and a fourth can't be picked until one of
    /// the three is taken off.
    @Test func everyStyleSaysWhatItMeansAndAFourthCantBePicked() {
        let meanings = StylePreferences.styleChoices.map(\.meaning)
        #expect(meanings.allSatisfy { !$0.isEmpty && $0.count <= 45 })
        #expect(Set(meanings).count == meanings.count)

        var preferences = StylePreferences(styles: [.minimal, .classic])
        #expect(StyleChoicesView.canTap(.street, in: preferences))
        preferences.toggle(.street)
        #expect(!StyleChoicesView.canTap(.sporty, in: preferences))
        #expect(StyleChoicesView.canTap(.street, in: preferences), "a chosen one can always be taken off")
        #expect(StyleChoicesView.note(for: preferences) == "Take one off to choose another.")
        #expect(StyleChoicesView.note(for: StylePreferences()) == "Choose up to 3 you lean to.")
    }

    @Test func theSummaryLineNamesTheFit() {
        let profile = StyleProfile(preferences: StylePreferences(lovedColors: [.navy], fit: .relaxed))
        #expect(StyleSummary
            .line(for: profile, hiddenCount: 0, on: TripFixtures.now) == "1 color you love · relaxed fit")
    }

    private var pieces: [Item] {
        [
            clothes("1", .top, .relaxed, name: "Linen shirt"), clothes("2", .bottom, .regular, name: "Chinos"),
            clothes("3", .top, .regular, name: "Tee"), clothes("4", .shoes, .regular, name: "Sneakers"),
            clothes("5", .outerwear, .regular, name: "Coat"),
        ]
    }

    /// The list puts the pieces tagged Regular first, tops and bottoms before the rest, and leaves out what has no
    /// fit. A row already listed keeps its place when its fit changes; a new piece joins and a deleted one leaves.
    @Test func theFitListKeepsItsRowsStillAndFollowsTheCloset() {
        let opened = StyleSummary.fitListOrder(pieces)
        #expect(opened == ["3", "2", "5", "1"])

        var edited = pieces
        edited[2].fit = .oversized
        #expect(StyleSummary.fitListOrder(edited, keeping: opened) == opened, "the tee stays first")
        #expect(StyleSummary.fitListOrder(edited) == ["2", "5", "1", "3"], "opened afresh, it sorts")

        let changed = edited.filter { $0.id != "5" } + [clothes("6", .bottom, .regular, name: "Jeans")]
        #expect(StyleSummary.fitListOrder(changed, keeping: opened) == ["3", "2", "1", "6"])
        var refiled = edited
        refiled[1].category = .shoes
        #expect(StyleSummary.fitListOrder(refiled, keeping: opened) == ["3", "5", "1"])
    }

    /// Taps are kept and nothing is written until the list is left. Then the changed fits are saved together: the
    /// store has them, nothing else on the pieces changed, Today's suggestions are due again once, and leaving a
    /// second time (the app going to the background, then the screen closing) writes nothing more.
    @Test func fitsAreSavedTogetherWhenTheListIsLeft() throws {
        let context = container.mainContext
        let records = pieces.map { ItemRecord(item: $0) }
        records.forEach(context.insert)
        records[1].formality = 4
        try context.save()
        let today = makeTodayModel()
        let key = { TodayRefreshKey(model: today, closet: records.map(\.item), profile: StyleProfile()) }
        let before = key()

        let edits = PieceFits()
        edits.reconcile(with: records.map(\.item))
        edits.choose(.slim, for: records[1])
        edits.choose(.oversized, for: records[2])
        edits.choose(.relaxed, for: records[0])
        #expect(edits.fit(of: records[1]) == .slim)
        #expect(records.map(\.fit) == [.relaxed, .regular, .regular, .regular, .regular], "nothing written yet")
        #expect(key() == before, "Today isn't asked to start over on every tap")
        #expect(!context.hasChanges)

        #expect(edits.commit(to: records, in: context))
        #expect(key() != before)
        let after = key()
        #expect(edits.chosen.isEmpty && !edits.saveFailed)
        #expect(!context.hasChanges, "saved, not only set")

        let stored = try ModelContext(container).fetch(FetchDescriptor<ItemRecord>(sortBy: [SortDescriptor(\.itemID)]))
        #expect(stored.map(\.fit) == [.relaxed, .slim, .oversized, .regular, .regular])
        #expect(stored[1].formality == 4, "nothing but the fit is written")

        #expect(!edits.commit(to: records, in: context), "nothing left to save")
        #expect(key() == after)
        #expect(edits.order == ["3", "2", "5", "1"], "and the rows are where they were")

        // Opened again, the list is sorted afresh: only the coat still says Regular, so it comes first.
        edits.open(with: records.map(\.item))
        #expect(edits.order == ["5", "1", "3", "2"])
    }

    /// A choice made for a piece that has since been filed as shoes isn't written: shoes have no fit.
    @Test func aChoiceForAPieceThatIsNoLongerClothingIsDropped() {
        let context = container.mainContext
        let records = pieces.map { ItemRecord(item: $0) }
        records.forEach(context.insert)
        let edits = PieceFits()
        edits.open(with: records.map(\.item))
        edits.choose(.slim, for: records[1])
        edits.choose(.relaxed, for: records[2])
        records[1].category = .shoes

        #expect(edits.commit(to: records, in: context))
        #expect(records[1].fit == .regular)
        #expect(records[2].fit == .relaxed)
        #expect(edits.chosen.isEmpty)
    }
}
