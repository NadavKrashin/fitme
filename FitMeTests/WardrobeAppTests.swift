import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// Men's, women's or both, as the app asks for it and passes it on: the first run, Your style's line, Find online,
/// Insights, Check before you buy, and the words that name a first outfit or a repeated piece.
@MainActor
struct WardrobeAppTests {
    // MARK: The first run

    /// The style step waits for the choice; once made it's stored, so a relaunch on that step can go on.
    @Test func theStyleStepWaitsForTheChoiceAndARelaunchKeepsIt() throws {
        let suite = "WardrobeAppTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsOnboarding(suiteName: suite)
        let container = try Persistence.makeInMemoryContainer()
        let recorder = FeedbackRecorder(context: container.mainContext)
        store.save(step: OnboardingModel.Step.style.rawValue)

        #expect(!OnboardingView.canLeaveStyleStep(recorder.profile().preferences.wardrobe))
        recorder.statedTaste.wrappedValue.wardrobe = .womenswear
        #expect(OnboardingView.canLeaveStyleStep(recorder.profile().preferences.wardrobe))

        let relaunched = OnboardingModel(store: store, hasClothes: false, owedAIExplanation: nil)
        let stored = FeedbackRecorder(context: ModelContext(container)).profile().preferences
        #expect(relaunched.step == .style)
        #expect(stored.wardrobe == .womenswear)
        #expect(OnboardingView.canLeaveStyleStep(stored.wardrobe))
    }

    /// Choosing the clothes isn't taste: the rest of the step stays optional, and nothing else is set.
    @Test func choosingTheClothesSetsNothingElse() throws {
        let container = try Persistence.makeInMemoryContainer()
        let recorder = FeedbackRecorder(context: container.mainContext)

        recorder.statedTaste.wrappedValue.wardrobe = .both

        #expect(recorder.profile().preferences == StylePreferences(wardrobe: .both))
        #expect(recorder.profile().preferences.isEmpty)
    }

    // MARK: Your style's line

    @Test func yourStyleSaysTheChoiceFirst() {
        let line = { (preferences: StylePreferences) in
            StyleSummary.line(for: StyleProfile(preferences: preferences), hiddenCount: 0)
        }
        #expect(line(StylePreferences(wardrobe: .womenswear)) == "women's clothes")
        #expect(line(StylePreferences(wardrobe: .menswear)) == "men's clothes")
        #expect(line(StylePreferences(wardrobe: .both)) == "men's and women's clothes")
        #expect(line(StylePreferences(lovedColors: [.navy], fit: .relaxed, wardrobe: .womenswear))
            == "women's clothes · 1 color you love · relaxed fit")
        #expect(line(StylePreferences(lovedColors: [.navy])) == "1 color you love", "nothing said before it's chosen")
        #expect(line(StylePreferences()) == "Tell FitMe the colors you love and avoid, and see what it learned.")
    }

    // MARK: Find online

    private func searchTerms(_ query: ProductQuery) throws -> String {
        let url = try #require(query.destination)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        return try #require(items.first { $0.name == "q" }?.value)
    }

    /// The inbox and a closet piece both open Find online with `FindOnlineView.query`.
    @Test func findOnlineSearchesTheClosetsDepartment() throws {
        let terms = { (wardrobe: Wardrobe?) in
            try searchTerms(FindOnlineView.query(brand: "Uniqlo", itemDescription: "Black skirt", wardrobe: wardrobe))
        }
        #expect(try terms(nil) == "Uniqlo Black skirt men's")
        #expect(try terms(.menswear) == "Uniqlo Black skirt men's")
        #expect(try terms(.womenswear) == "Uniqlo Black skirt women's")
        #expect(try terms(.both) == "Uniqlo Black skirt")
        #expect(FindOnlineView.query(brand: nil, itemDescription: "", wardrobe: .both).destination == nil)
    }

    @Test func aPastedLinkIsOpenedWhateverTheWardrobe() {
        let link = "https://www.cos.com/en/p/123"
        for wardrobe in [nil] + Wardrobe.allCases.map(Optional.some) {
            let query = ProductQuery(brand: "COS", link: link, wardrobe: wardrobe)
            #expect(query.destination?.absoluteString == link)
        }
    }

    // MARK: Insights and Check before you buy

    /// A changed choice is a different analysis: the insights are worked out again, and not again for the same.
    @Test func insightsAreWorkedOutAgainForAnotherWardrobe() async {
        let asked = OSAllocatedUnfairLock(initialState: [Wardrobe]())
        let model = InsightsModel(analysis: { closet, wardrobe in
            asked.withLock { $0.append(wardrobe) }
            return ClosetAnalyzer().analyze(closet, wardrobe: wardrobe, candidates: [])
        })
        let closet = Array(StoreCheckFixtures.closet)

        await model.analyze(closet)
        await model.analyze(closet, wardrobe: .menswear)
        await model.analyze(closet, wardrobe: .womenswear)
        await model.analyze(closet, wardrobe: .womenswear)
        await model.analyze(closet, wardrobe: .both)

        #expect(asked.withLock { $0 } == [.menswear, .womenswear, .both], "no choice is menswear")
    }

    // MARK: Words

    @Test func aFirstOutfitCanBeADressWithWomensClothes() {
        #expect(Wardrobe.menswear.dressAndShoes == nil)
        #expect(Wardrobe.womenswear.dressAndShoes == "A dress and shoes are enough too.")
        #expect(Wardrobe.both.dressAndShoes == "A dress and shoes are enough too.")
    }

    @Test func aStapleWithoutAPhotoDoesntSpeakOfOne() {
        #expect(GapExamplesView.note(hasPhoto: true) == "You don't own this yet. The picture shows the kind of "
            + "piece, not a product to buy. Everything else in these outfits is from your closet.")
        #expect(GapExamplesView.note(hasPhoto: false)
            == "You don't own this yet. Everything else in these outfits is from your closet.")
        #expect(StaplePhotos.cutout(for: "gap-no-such-staple", wardrobe: .womenswear) == nil)
        #expect(StaplePhotos.cutout(for: "gap-no-such-staple", wardrobe: .menswear) == nil)
    }

    private func bundled(_ name: String) throws -> Data {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "png"), "\(name).png")
        return try Data(contentsOf: url)
    }

    /// A shared staple a women's closet is offered shows a women's cut of it; a men's closet, and one with both,
    /// keep the photo they had. Each is compared with its own file, so a fallback can't stand in for a missing cut.
    @Test func aWomensClosetSeesTheWomensCutOfASharedStaple() throws {
        let ids = ["gap-white-oxford", "gap-brown-boots", "gap-dark-jeans", "gap-navy-blazer", "gap-camel-overcoat"]
        for id in ids {
            let mens = try bundled(id)
            let womens = try bundled("\(id)-women")

            #expect(StaplePhotos.cutout(for: id, wardrobe: .womenswear) == womens, "\(id)")
            #expect(StaplePhotos.cutout(for: id, wardrobe: .menswear) == mens, "\(id)")
            #expect(StaplePhotos.cutout(for: id, wardrobe: .both) == mens, "\(id)")
            #expect(mens != womens, "\(id)")
        }
    }

    /// A women's staple has one photo, whoever's closet it's suggested to.
    @Test func aWomensStapleLooksTheSameForEveryWardrobe() throws {
        let dress = try bundled("gap-black-dress")
        for wardrobe in Wardrobe.allCases {
            #expect(StaplePhotos.cutout(for: "gap-black-dress", wardrobe: wardrobe) == dress, "\(wardrobe)")
        }
    }

    @Test func aTripSaysWhenADressRepeats() {
        let byID = Dictionary(uniqueKeysWithValues: [
            Item(id: "dress", name: "Navy dress", category: .onePiece, colors: [], formality: 3, warmth: 2),
            Item(id: "top", name: "White tee", category: .top, colors: [], formality: 2, warmth: 1),
            Item(id: "jeans", name: "Jeans", category: .bottom, colors: [], formality: 2, warmth: 3),
            Item(id: "flats", name: "Flats", category: .shoes, colors: [], formality: 3, warmth: 2),
        ].map { ($0.id, $0) })
        let dress = PlannedOutfit(dayIndex: 1, occasion: .casual, itemIDs: ["dress", "flats"], repeatsAPiece: true)
        let top = PlannedOutfit(dayIndex: 2, occasion: .casual, itemIDs: ["top", "jeans", "flats"], repeatsAPiece: true)
        let fresh = PlannedOutfit(dayIndex: 0, occasion: .casual, itemIDs: ["dress", "flats"])

        #expect(TripPlanner.repeatedPiece(in: dress, itemsByID: byID) == "dress")
        #expect(TripPlanner.repeatedPiece(in: top, itemsByID: byID) == "top")
        #expect(TripPlanner.repeatsNote(for: [fresh], itemsByID: byID) == nil)
        #expect(TripPlanner.repeatsNote(for: [fresh, top], itemsByID: byID)
            == "1 outfit repeats a top before it's washed. Add a top, or plan laundry.")
        #expect(TripPlanner.repeatsNote(for: [fresh, dress], itemsByID: byID)
            == "1 outfit repeats a dress before it's washed. Add a dress, or plan laundry.")
        #expect(TripPlanner.repeatsNote(for: [dress, top], itemsByID: byID)
            == "2 outfits repeat a top or a dress before it's washed. Add a top or a dress, or plan laundry.")
    }
}

/// Check before you buy works the closet out again when the choice changes, and not when it doesn't.
@MainActor
struct WardrobeStoreCheckTests: StoreCheckTesting {
    let container = try! Persistence.makeInMemoryContainer()
    let baselines = Counter()
    let considered = Counter()

    @Test func theBaselineIsWorkedOutAgainForAnotherWardrobe() async {
        let check = model()
        await check.check(load(photo), closet: closet)
        check.startOver()
        check.wardrobe = .menswear
        await check.check(load(Data("same".utf8)), closet: closet)
        #expect(baselines.total == 1, "no choice is menswear")

        check.startOver()
        check.wardrobe = .womenswear
        await check.check(load(Data("women's".utf8)), closet: closet)
        #expect(baselines.total == 2)
    }
}
