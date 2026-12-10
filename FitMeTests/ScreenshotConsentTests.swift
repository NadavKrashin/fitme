import Foundation
import Testing
@testable import FitMe

/// Tests run in the Debug configuration, which includes the staging-only demo stage. Screenshot mode starts with
/// studio photos allowed, and a switch turned in the demo stays in the demo.
struct ScreenshotConsentTests {
    @Test func aDemoAnswerNeverChangesTheOwnersAnswer() {
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: UserDefaultsAIConsent.studioKey)
        defer { defaults.set(before, forKey: UserDefaultsAIConsent.studioKey) }
        defaults.set(AIConsent.allowed.rawValue, forKey: UserDefaultsAIConsent.studioKey)
        let stage = ScreenshotConsent()
        #expect(stage.readStudio() == .allowed)

        stage.writeStudio(.declined)

        #expect(stage.readStudio() == .declined)
        #expect(UserDefaultsAIConsent().readStudio() == .allowed)
    }

    /// Nothing left unanswered, so no explanation covers a store screenshot.
    @Test @MainActor func theDemoOwesNoExplanation() {
        #expect(AIConsentModel(store: ScreenshotConsent()).owedExplanation == nil)
    }
}
