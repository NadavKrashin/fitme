import Foundation
import Testing
@testable import FitMe

/// Tests run in the Debug configuration, which includes the staging-only demo stage. Screenshot mode asks the studio
/// question as the app does, but its answer stays in the demo.
struct ScreenshotConsentTests {
    @Test func aDemoAnswerNeverChangesTheOwnersAnswer() {
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: UserDefaultsAIConsent.studioKey)
        defer { defaults.set(before, forKey: UserDefaultsAIConsent.studioKey) }
        defaults.set(AIConsent.declined.rawValue, forKey: UserDefaultsAIConsent.studioKey)
        let stage = ScreenshotConsent()
        #expect(stage.readStudio() == .notAsked)

        stage.writeStudio(.allowed)

        #expect(stage.readStudio() == .allowed)
        #expect(UserDefaultsAIConsent().readStudio() == .declined)
    }
}
