import Foundation
import Testing
import UIKit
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

    private func launch(
        _ flag: Flag,
        hasClothes: Bool = false,
        owed: AIExplanation? = .firstRun
    ) -> OnboardingModel {
        OnboardingModel(store: flag, hasClothes: hasClothes, owedAIExplanation: owed)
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
        #expect(launch(midRun, hasClothes: true, owed: nil).isDone)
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

        let secondLaunch = launch(flag, owed: nil)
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
        let model = launch(flag, owed: nil)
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
        #expect(launch(flag, owed: nil).step == .ai)
        #expect(!launch(flag, owed: nil).isDone)
    }

    /// A run closed past the AI step with its explanation still owed goes back to it: from the last step, "Take
    /// photos" would finish the run and open the camera as the explanation's sheet appears.
    @Test(arguments: [AIExplanation.firstRun, .update])
    func aRunPastTheAIStepWithItsExplanationOwedGoesBackToIt(owed: AIExplanation) {
        for step in [OnboardingModel.Step.weather, .style, .closet] {
            let flag = Flag()
            flag.step = step.rawValue
            let model = launch(flag, owed: owed)
            #expect(model.step == .ai, "\(step)")
            #expect(flag.step == OnboardingModel.Step.ai.rawValue)
            #expect(!model.isDone)
        }
    }

    /// With nothing owed the run goes on where it was; before the AI step it does either way.
    @Test func aRunResumesWhereItWasWhenNothingIsOwed() {
        for step in OnboardingModel.Step.allCases {
            let flag = Flag()
            flag.step = step.rawValue
            #expect(launch(flag, owed: nil).step == step)
        }
        let atWelcome = Flag()
        atWelcome.step = OnboardingModel.Step.welcome.rawValue
        #expect(launch(atWelcome, owed: .update).step == .welcome)
        #expect(launch(Flag(), owed: .update).step == .ai, "nothing on record, Claude allowed, the rest never asked")
    }

    // MARK: Add your first clothes

    /// The studio photo is shown only when FitMe would make one; the line under the example says what happens to
    /// each photo in each case.
    @Test func theClosetStepShowsWhatFitMeWouldMake() {
        let studio = OnboardingView.closetExample(isAIOn: true, studioMaySend: true, buildMakesStudio: true)
        #expect(studio == .studioPhoto)
        #expect(studio.showsStudio)
        #expect(studio.line
            == "FitMe turns each photo into a clean picture and fills in the details for you to check.")

        let studioOff = OnboardingView.closetExample(isAIOn: true, studioMaySend: false, buildMakesStudio: true)
        let noStudioInThisBuild = OnboardingView.closetExample(
            isAIOn: true,
            studioMaySend: true,
            buildMakesStudio: false
        )
        for example in [studioOff, noStudioInThisBuild] {
            #expect(example == .aiWithoutStudio)
            #expect(!example.showsStudio)
            #expect(example.line == "FitMe removes the background and fills in the details for you to check.")
        }

        let aiOff = OnboardingView.closetExample(isAIOn: false, studioMaySend: false, buildMakesStudio: true)
        #expect(aiOff == .noAI)
        #expect(!aiOff.showsStudio)
        #expect(aiOff.line == "FitMe removes the background, and you fill in the details.")
    }

    /// The example is in every build, not only the demo's.
    @Test(arguments: ["ExamplePhoto", "ExampleStudio"])
    func theExamplePicturesAreBundled(name: String) throws {
        let image = try #require(UIImage(named: name, in: .main, with: nil))
        #expect(image.size.width > 0)
    }

    @Test func aDraftsStudioNoteSaysItCanBeAddedNow() {
        #expect(StudioPhotoControls.Place.draft.pendingNote
            == "Making a studio photo… You can add this piece now. The photo will follow it into your closet.")
        #expect(StudioPhotoControls.Place.closet.pendingNote == "Making a studio photo…")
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
