import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

@MainActor
struct TodayModelTests {
    let closet = try! DemoCloset.items()
    let container = try! Persistence.makeInMemoryContainer()

    @Test func suggestsValidOutfitsForTheChosenOccasion() async {
        let model = makeTodayModel()
        model.occasion = .formal

        await model.refresh(closet: closet, profile: StyleProfile())

        #expect(!model.suggestions.isEmpty)
        #expect(model.suggestions.count <= 5)
        for suggestion in model.suggestions {
            #expect(Rules.isValid(suggestion.outfit, context: model.context()))
        }
    }

    @Test func withoutSuggestionsItSaysWhatTheClosetIsMissing() {
        let noShoes = closet.filter { $0.category != .shoes }
        #expect(TodayModel.noSuggestionsMessage(closet: noShoes)
            == "Your closet has no shoes yet, and every outfit needs them. Add some to see suggestions.")
        let onlyShoes = closet.filter { $0.category == .shoes }
        #expect(TodayModel.noSuggestionsMessage(closet: onlyShoes)
            == "Your closet has no tops or bottoms yet, and every outfit needs them. Add some to see suggestions.")
        #expect(TodayModel.noSuggestionsMessage(closet: closet)
            == "Nothing in your closet suits this occasion and weather yet.")
    }

    @Test func whenNothingIsWarmEnoughItSaysACoatIsMissing() {
        let outfit = Outfit(items: Array(closet.prefix(1)))
        let breakdown = OutfitScorer().score(outfit, context: makeTodayModel().context())
        let tooCold = ScoredOutfit(outfit: outfit, breakdown: breakdown, isWarmEnough: false)
        let warm = ScoredOutfit(outfit: outfit, breakdown: breakdown)

        let note = "Nothing in your closet is warm enough for -5°. A winter coat would cover it; "
            + "these are the warmest you have."
        #expect(TodayModel.coldNote(for: [tooCold], coolestC: -4.6) == note)
        #expect(TodayModel.coldNote(for: [warm], coolestC: -4.6) == nil)
        #expect(TodayModel.coldNote(for: [], coolestC: -4.6) == nil)
    }

    /// The cold note names the temperature the person is dressed for (Codex review, 2026-12-03: it named the
    /// forecast, so someone who feels the cold read "nothing is warm enough for 9°" while dressed for 3°).
    @Test func theColdNoteUsesTheTemperatureSetting() async {
        let layers: Set<ItemCategory> = [.outerwear, .midLayer]
        let noLayers = closet.filter { !layers.contains($0.category) }
        let model = makeTodayModel()
        model.feelsLikeC = 9
        let feelsTheCold = StyleProfile(temperatureFeel: .runsVeryCold)

        await model.refresh(closet: noLayers, profile: feelsTheCold)

        #expect(model.coldNote(profile: feelsTheCold)?.contains("warm enough for 3°") == true)
    }

    /// ✕ on a suggestion the stylist also picked hides the stylist's card too; undo brings both back (Codex review,
    /// 2026-12-03).
    @Test func dismissingASuggestionHidesItsStylistPick() async throws {
        let model = makeTodayModel(stylist: FakeStylist(picksBest: true))
        let recorder = FeedbackRecorder(context: container.mainContext)
        await model.refresh(closet: closet, profile: StyleProfile())
        await model.askStylist(closet: closet, profile: StyleProfile())
        let outfit = try #require(model.suggestions.first)
        #expect(model.stylistPicks.map(\.outfit) == [outfit])

        model.dismiss(outfit, recorder: recorder)
        #expect(model.stylistPicks.isEmpty)
        #expect(model.stylistDisplay == .idle, "with every pick hidden, offer to ask again")

        let undo = try #require(model.toast?.undo)
        undo()
        #expect(model.stylistPicks.map(\.outfit) == [outfit])
        #expect(model.stylistDisplay == model.stylist)
    }

    @Test func emptyClosetGivesNoSuggestions() async {
        let model = makeTodayModel()
        await model.refresh(closet: [], profile: StyleProfile())
        #expect(model.suggestions.isEmpty)
    }

    @Test func anchoredSuggestionsAllIncludeTheItem() async throws {
        let sweater = try #require(closet.first { $0.id == "t13" })
        let model = makeTodayModel(anchor: sweater)
        model.feelsLikeC = 12

        await model.refresh(closet: closet, profile: StyleProfile())

        #expect(!model.suggestions.isEmpty)
        #expect(model.suggestions.allSatisfy { $0.outfit.contains(sweater) })
    }

    private func modelWithSuggestions() async throws -> (TodayModel, FeedbackRecorder) {
        let model = makeTodayModel()
        await model.refresh(closet: closet, profile: StyleProfile())
        try #require(model.suggestions.count >= 2)
        return (model, FeedbackRecorder(context: container.mainContext))
    }

    /// Regression: liking an outfit used to overwrite "worn", so "Wear this" came back.
    @Test func savingKeepsTheOutfitWorn() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[0]

        model.toggleWorn(outfit, recorder: recorder)
        model.toggleSaved(outfit, isSaved: false, recorder: recorder)

        #expect(recorder.wearEntry(for: outfit.id) != nil)
    }

    /// ✕ used to hide an outfit only until the app restarted; the stored profile now keeps it out.
    @Test func aDismissedOutfitStaysHiddenAfterARestart() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[1]
        model.dismiss(outfit, recorder: recorder)

        let relaunched = makeTodayModel()
        await relaunched.refresh(closet: closet, profile: recorder.profile())

        #expect(!relaunched.suggestions.contains { $0.id == outfit.id })
    }

    @Test func dismissingHidesWithAnUndoThatRestoresIt() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[1]

        model.dismiss(outfit, recorder: recorder)

        #expect(!model.suggestions.contains(outfit))
        #expect(recorder.profile().affinityScore(outfit.outfit.coreItems, on: .now) < 0.5)
        let undo = try #require(model.toast?.undo, "dismissing offers an undo")

        undo()

        #expect(model.suggestions[1] == outfit, "back in its old place")
        #expect(recorder.profile().affinityScore(outfit.outfit.coreItems, on: .now) == 0.5)
        await model.refresh(closet: closet, profile: recorder.profile())
        #expect(model.suggestions.contains(outfit), "no longer hidden after undo")
    }

    @Test func savingStoresTheOutfitAndUnsavingRemovesIt() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[0]

        model.toggleSaved(outfit, isSaved: false, recorder: recorder)
        let saved = try container.mainContext.fetch(FetchDescriptor<SavedOutfit>())
        #expect(saved.map(\.outfitID) == [outfit.id])
        #expect(saved.first?.occasion == model.occasion)
        #expect(model.toast?.message.hasPrefix("Saved") == true)
        #expect(recorder.profile().affinityScore(outfit.outfit.coreItems, on: .now) > 0.5)

        model.toggleSaved(outfit, isSaved: true, recorder: recorder)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<SavedOutfit>()) == 0)
        #expect(recorder.profile().affinityScore(outfit.outfit.coreItems, on: .now) == 0.5)
    }

    /// "Wear this" logs today's outfit; tapping it again takes the wear back, as the Undo does.
    @Test func wearingAgainTakesItBack() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[0]
        for item in outfit.outfit.items {
            container.mainContext.insert(ItemRecord(item: item))
        }

        model.toggleWorn(outfit, recorder: recorder)
        var records = try container.mainContext.fetch(FetchDescriptor<ItemRecord>())
        #expect(records.allSatisfy { $0.wearCount == 1 && $0.lastWorn != nil })
        #expect(try container.mainContext.fetchCount(FetchDescriptor<WearEntry>()) == 1)

        model.toggleWorn(outfit, recorder: recorder)
        records = try container.mainContext.fetch(FetchDescriptor<ItemRecord>())
        #expect(records.allSatisfy { $0.wearCount == 0 && $0.lastWorn == nil })
        #expect(try container.mainContext.fetchCount(FetchDescriptor<WearEntry>()) == 0)
        #expect(recorder.profile().isEmpty)
    }

    @Test func wearingOffersAnUndo() async throws {
        let (model, recorder) = try await modelWithSuggestions()
        let outfit = model.suggestions[0]

        model.toggleWorn(outfit, recorder: recorder)
        let undo = try #require(model.toast?.undo)
        undo()

        #expect(recorder.wearEntry(for: outfit.id) == nil)
    }

    /// "Swap" in an outfit's pieces replaces the suggestion where it was, so the list doesn't jump.
    @Test func aSwapReplacesTheSuggestionInPlace() async throws {
        let (model, _) = try await modelWithSuggestions()
        let original = model.suggestions[1]
        let shoes = try #require(original.outfit.shoes)
        let swapped = try #require(
            model.swaps(replacing: shoes, in: original.outfit, closet: closet, profile: StyleProfile()).first
        )

        model.replace(original.outfit, with: swapped)

        #expect(model.suggestions[1] == swapped)
        #expect(model.suggestions[1].outfit.shoes != shoes)
        #expect(model.toast?.message == "Swapped")
    }

    @Test func weatherFillsTemperatureAndRain() async {
        let model = makeTodayModel()
        await model.loadWeather()

        #expect(model.feelsLikeC == 9)
        #expect(model.isRainy)
        guard case .loaded = model.weather else {
            Issue.record("expected loaded weather, got \(model.weather)")
            return
        }
    }

    /// The forecast's range for the rest of the day reaches the engine, until the user sets a temperature by hand.
    @Test func theDaysRangeHoldsUntilTheSliderMoves() async {
        let model = makeTodayModel()
        await model.loadWeather()
        #expect(model.context().weather.dayRange == 5 ... 12)

        model.feelsLikeC = 15
        #expect(model.context().weather.dayRange == nil)
    }

    @Test func weatherFailureKeepsManualValues() async {
        let model = makeTodayModel(weather: FakeWeather(result: .failure(.locationDenied)))
        model.feelsLikeC = 25

        await model.loadWeather()

        #expect(model.feelsLikeC == 25)
        #expect(model.weather == .failed(WeatherError.locationDenied.userMessage))
    }

    @Test func stylistPicksComeFromTheCandidates() async throws {
        let model = makeTodayModel()
        await model.askStylist(closet: closet, profile: StyleProfile())

        guard case let .picked(picks) = model.stylist else {
            Issue.record("expected picks, got \(model.stylist)")
            return
        }
        let pick = try #require(picks.first)
        #expect(Rules.isValid(pick.outfit.outfit, context: model.context()))
    }

    @Test func stylistErrorsAreExplained() async {
        let model = makeTodayModel(stylist: FakeStylist(error: ClaudeError.missingAPIKey))
        await model.askStylist(closet: closet, profile: StyleProfile())
        #expect(model.stylist == .failed(ClaudeError.missingAPIKey.userMessage))
    }

    @Test func rainToggleRaisesChanceOfRain() {
        let model = makeTodayModel()
        model.isRainy = true
        #expect(model.context().weather.isRainy)
    }

    @Test func colorMoodReachesTheEngine() {
        let model = makeTodayModel()
        #expect(model.context().palette == .balanced)
        model.palette = .neutral
        #expect(model.context().palette == .neutral)
    }
}
