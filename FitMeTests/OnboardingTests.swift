import Foundation
import Testing
@testable import FitMe

@MainActor
struct OnboardingTests {
    private final class Flag: OnboardingStoring, @unchecked Sendable {
        // Unchecked: tests touch it from one task at a time.
        var done = false
        var step: Int?

        func isDone() -> Bool {
            done
        }

        func markDone() {
            done = true
        }

        func savedStep() -> Int? {
            step
        }

        func save(step: Int) {
            self.step = step
        }
    }

    private func launch(_ flag: Flag, hasClothes: Bool = false, hasAnsweredAI: Bool = false) -> OnboardingModel {
        OnboardingModel(store: flag, hasClothes: hasClothes, hasAnsweredAI: hasAnsweredAI)
    }

    @Test func aNewUserWalksThroughEachStepOnce() {
        let flag = Flag()
        let model = launch(flag)
        #expect(!model.isDone)
        #expect(model.step == .welcome)
        model.advance()
        #expect(model.step == .ai)
        model.advance()
        #expect(model.step == .weather)
        model.advance()
        #expect(model.step == .style)
        model.advance()
        #expect(model.step == .closet)
        model.advance()
        #expect(model.isDone)
        #expect(launch(flag).isDone)
    }

    /// Back goes one step and is remembered, so reopening the app lands on the step being looked at.
    @Test func backGoesOneStepAndStopsAtTheFirst() {
        let flag = Flag()
        let model = launch(flag)
        model.back()
        #expect(model.step == .welcome)
        model.advance()
        model.advance()
        model.back()
        #expect(model.step == .ai)
        #expect(launch(flag).step == .ai)
    }

    /// Someone with clothes in the closet used FitMe before onboarding existed, whatever else is on record.
    @Test func someoneWithAClosetSkipsIt() {
        let flag = Flag()
        #expect(launch(flag, hasClothes: true).isDone)
        #expect(flag.done)

        let midRun = Flag()
        midRun.step = OnboardingModel.Step.closet.rawValue
        #expect(launch(midRun, hasClothes: true, hasAnsweredAI: true).isDone)
    }

    /// Answering the AI question and then closing the app must not end the first run: the next launch goes on from
    /// the step it stopped at, so the weather, the taste and the first photos are still asked (Codex review,
    /// 2026-12-03).
    @Test func aFirstRunClosedPartWayGoesOnFromWhereItStopped() {
        let flag = Flag()
        let firstLaunch = launch(flag)
        firstLaunch.advance()
        firstLaunch.advance()
        #expect(firstLaunch.step == .weather)

        let secondLaunch = launch(flag, hasAnsweredAI: true)
        #expect(!secondLaunch.isDone)
        #expect(secondLaunch.step == .weather)
        secondLaunch.advance()
        #expect(secondLaunch.step == .style)

        // Closed on the very first page, before any answer: it starts there again.
        let untouched = Flag()
        _ = launch(untouched)
        #expect(!launch(untouched).isDone)
        #expect(launch(untouched).step == .welcome)
    }

    /// A first run left on a build that didn't record its step: the AI question is answered, the closet is empty,
    /// and nothing else is known. The rest of the run is right for that person, and for someone from before
    /// onboarding who never added clothes.
    @Test func aRunWithNoStepOnRecordGoesOnAfterTheAIQuestion() {
        let flag = Flag()
        let model = launch(flag, hasAnsweredAI: true)
        #expect(!model.isDone)
        #expect(model.step == .weather)
        #expect(flag.step == OnboardingModel.Step.weather.rawValue)
    }

    /// A step on record is where the run goes on, whatever was answered on it: Back to the AI question shows it
    /// again, and so does reopening the app there. Back and a relaunch must agree (Codex review, 2026-12-03).
    @Test func backToAnAnsweredQuestionAndARelaunchAgree() {
        let flag = Flag()
        let model = launch(flag)
        model.advance()
        model.advance()
        #expect(model.step == .weather)

        model.back()
        #expect(model.step == .ai)
        #expect(launch(flag, hasAnsweredAI: true).step == .ai)
        #expect(!launch(flag, hasAnsweredAI: true).isDone)
    }

    @Test func theStepIsStoredInUserDefaults() {
        let suite = "OnboardingTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        #expect(UserDefaultsOnboarding(suiteName: suite).savedStep() == nil)
        UserDefaultsOnboarding(suiteName: suite).save(step: 2)
        #expect(UserDefaultsOnboarding(suiteName: suite).savedStep() == 2)
    }

    @Test func addingClothesFromAnywhereOpensTheCloset() {
        let navigation = AppNavigation()
        navigation.addClothes(.camera)
        #expect(navigation.tab == .closet)
        #expect(navigation.addRequest == .camera)
    }

    @Test func storedInUserDefaults() {
        let suite = "OnboardingTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        #expect(!UserDefaultsOnboarding(suiteName: suite).isDone())
        UserDefaultsOnboarding(suiteName: suite).markDone()
        #expect(UserDefaultsOnboarding(suiteName: suite).isDone())
    }
}
