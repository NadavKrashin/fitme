import Foundation
import Testing
@testable import FitMe

/// App Review 5.1.2(i): nothing goes to a third-party AI until the user allows it.
struct AIConsentTests {
    private func call(_ consent: AIConsent) async throws -> RecordingTransport {
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        let access = ConsentGatedAccess(inner: OwnKeyAccess(apiKey: { "sk-test" }), consent: ConsentBox(consent))
        _ = try await ClaudeClient(access: access, transport: transport).structuredOutput(StructuredRequest(
            feature: .tag,
            model: "claude-opus-5-5",
            effort: "low",
            system: "Tag it.",
            content: [.jpeg(Data([0xFF, 0xD8]))],
            schema: .object(["type": .string("object")])
        ))
        return transport
    }

    @Test(arguments: [AIConsent.notAsked, .declined])
    func nothingIsSentWithoutPermission(consent: AIConsent) async {
        await #expect(throws: ClaudeError.consentNeeded) { try await call(consent) }
    }

    @Test func allowedRequestsGoThrough() async throws {
        #expect(await try call(.allowed).requests.count == 1)
    }

    @Test @MainActor func theAnswerIsKept() {
        let store = ConsentBox(.notAsked)
        let model = AIConsentModel(store: store)
        #expect(model.consent == .notAsked)
        model.answer(allowed: true)
        #expect(store.value == .allowed)
        model.answer(allowed: false)
        #expect(AIConsentModel(store: store).consent == .declined)
    }

    /// Turned on in Settings, by the studio switch or by Claude coming back on with studio photos allowed, the photos
    /// waiting for studio photos are sent; nothing else starts them.
    @Test @MainActor func settingsSaysWhenStudioPhotosComeOn() {
        let claudeOff = AIConsentModel(store: ConsentBox(.declined, studio: .allowed))
        #expect(claudeOff.turnsOnStudio { $0.answer(allowed: true) })

        let studioOff = AIConsentModel(store: ConsentBox(.allowed, studio: .declined))
        #expect(studioOff.turnsOnStudio { $0.answerStudio(allowed: true) })
        #expect(!studioOff.turnsOnStudio { $0.answerStudio(allowed: true) }, "already on")
        #expect(!studioOff.turnsOnStudio { $0.answerStudio(allowed: false) })
        #expect(!studioOff.turnsOnStudio { $0.answerChat(allowed: true) })

        let neither = AIConsentModel(store: ConsentBox(.declined, studio: .declined))
        #expect(!neither.turnsOnStudio { $0.answer(allowed: true) }, "Claude on, studio photos still off")
    }

    @Test func storedInUserDefaults() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsAIConsent(suiteName: suite)
        #expect(store.read() == .notAsked)
        store.write(.allowed)
        #expect(UserDefaultsAIConsent(suiteName: suite).read() == .allowed)
    }

    @Test @MainActor func theChatHasItsOwnAnswer() {
        let store = ConsentBox(.allowed)
        let model = AIConsentModel(store: store)
        #expect(model.chatConsent == .notAsked)
        #expect(!model.chatMaySend)

        model.answerChat(allowed: true)
        #expect(store.chat == .allowed)
        #expect(model.chatMaySend)
        #expect(AIConsentModel(store: store).chatMaySend)

        model.answerChat(allowed: false)
        #expect(!model.chatMaySend)
        #expect(store.chat == .declined)
    }

    /// Claude off stops the chat; on again, the chat is as it was, without asking again.
    @Test @MainActor func turningClaudeOffAndOnKeepsTheChatsAnswer() {
        let model = AIConsentModel(store: ConsentBox(.allowed, chat: .allowed))
        model.answer(allowed: false)
        #expect(!model.chatMaySend)
        #expect(model.chatConsent == .allowed)
        model.answer(allowed: true)
        #expect(model.chatMaySend)
    }

    @Test func theChatsAnswerIsStoredApart() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsAIConsent(suiteName: suite)
        store.write(.allowed)
        #expect(store.readChat() == .notAsked)
        store.writeChat(.declined)
        #expect(UserDefaultsAIConsent(suiteName: suite).readChat() == .declined)
        #expect(UserDefaultsAIConsent(suiteName: suite).read() == .allowed)
    }

    @Test func turnedOffClaudeExplainsItself() {
        #expect(ClaudeError.consentNeeded.userMessage.contains("Settings"))
        #expect(!ClaudeError.consentNeeded.isRetryable)
    }

    /// Studio photos go to Google: their own answer, whatever the answer about Claude, and kept apart.
    @Test @MainActor func studioPhotosHaveTheirOwnAnswer() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsAIConsent(suiteName: suite)
        store.write(.declined)
        let model = AIConsentModel(store: store)
        #expect(model.studioConsent == .notAsked)
        #expect(!model.isStudioAllowed)

        model.answerStudio(allowed: true)
        #expect(AIConsentModel(store: UserDefaultsAIConsent(suiteName: suite)).isStudioAllowed)
        #expect(store.read() == .declined)
        #expect(store.readChat() == .notAsked)

        model.answerStudio(allowed: false)
        #expect(model.studioConsent == .declined)
        #expect(store.readStudio() == .declined)
    }

    /// The studio question changed to name Claude's check of each drawing: a yes to the question before it counts as
    /// never asked, so the update's explanation is owed and nothing is sent until it's answered; a no stays a no.
    @Test @MainActor func aYesToTheStudioQuestionBeforeTheClaudeCheckIsAskedAgain() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)
        defaults?.set(AIConsent.allowed.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        let store = UserDefaultsAIConsent(suiteName: suite)
        store.write(.allowed)

        #expect(store.readStudio() == .notAsked)
        #expect(!store.studioMaySend)
        #expect(AIConsentModel(store: store).hasUnansweredFeatures)
        #expect(AIConsentModel(store: store).owedExplanation == .update)

        AIConsentModel(store: store).answerStudio(allowed: true)
        #expect(store.readStudio() == .allowed)
        #expect(store.studioMaySend)

        defaults?.removeObject(forKey: UserDefaultsAIConsent.studioKey)
        defaults?.set(AIConsent.declined.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        #expect(store.readStudio() == .declined, "a no isn't asked again")
    }

    /// Codex review: an older build reads only the earlier key. A no given here reaches it, so installing an older
    /// TestFlight build over this one can't start sending again; a yes here doesn't.
    @Test func aStudioNoReachesTheKeyAnOlderBuildReads() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)
        let store = UserDefaultsAIConsent(suiteName: suite)

        // Codex review: each case starts where a copied yes would show. Absent or a no, a yes leaves it as it was.
        store.writeStudio(.allowed)
        #expect(defaults?.string(forKey: UserDefaultsAIConsent.earlierStudioKey) == nil)
        defaults?.set(AIConsent.declined.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        store.writeStudio(.allowed)
        #expect(defaults?.string(forKey: UserDefaultsAIConsent.earlierStudioKey) == AIConsent.declined.rawValue)

        // A yes the older build was given is taken back by a no here.
        defaults?.set(AIConsent.allowed.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        store.writeStudio(.declined)
        #expect(defaults?.string(forKey: UserDefaultsAIConsent.earlierStudioKey) == AIConsent.declined.rawValue)
        #expect(store.readStudio() == .declined)
    }

    /// Codex review: a studio photo is drawn from Claude's box, so with Claude off it can't be made; nothing is owed
    /// about it, and nothing is sent even if it was allowed before.
    @Test @MainActor func studioPhotosNeedClaude() {
        let store = ConsentBox(.declined, chat: .declined, studio: .notAsked)
        let model = AIConsentModel(store: store)
        #expect(!model.hasUnansweredFeatures)
        #expect(!model.studioMaySend)

        model.answer(allowed: true)
        #expect(model.hasUnansweredFeatures)
        #expect(!model.studioMaySend)
        model.answerStudio(allowed: true)
        #expect(model.studioMaySend)

        model.answer(allowed: false)
        #expect(!model.studioMaySend)
        #expect(!store.studioMaySend)
    }

    // MARK: One explanation, everything on

    @Test @MainActor func continueTurnsEverythingOn() {
        let store = ConsentBox(.notAsked)
        let model = AIConsentModel(store: store)
        #expect(model.owedExplanation == .firstRun)

        model.turnOn()

        #expect((store.value, store.chat, store.studio) == (.allowed, .allowed, .allowed))
        #expect(model.chatMaySend)
        #expect(model.studioMaySend)
        #expect(store.studioMaySend)
        #expect(model.owedExplanation == nil)
    }

    /// A no is changed only by its own switch.
    @Test @MainActor func continueKeepsANoAsANo() {
        let store = ConsentBox(.declined, chat: .declined, studio: .declined)
        let model = AIConsentModel(store: store)

        model.turnOn()

        #expect(store.value == .allowed)
        #expect(store.chat == .declined)
        #expect(store.studio == .declined)
        #expect(!model.chatMaySend)
        #expect(!model.studioMaySend)
        #expect(model.owedExplanation == nil)
    }

    /// "Continue without AI" says nothing about the chat or studio photos: a later Continue (AI turned on in
    /// Settings) turns them on.
    @Test @MainActor func continueWithoutAILeavesTheRestForLater() {
        let store = ConsentBox(.notAsked)
        let model = AIConsentModel(store: store)

        model.answer(allowed: false)

        #expect((store.value, store.chat, store.studio) == (.declined, .notAsked, .notAsked))
        #expect(model.owedExplanation == nil, "nothing to explain while AI is off")
        #expect(model.isAnyFeatureUnasked)
        #expect(!model.chatMaySend)
        #expect(!model.studioMaySend)

        model.turnOn()
        #expect((store.value, store.chat, store.studio) == (.allowed, .allowed, .allowed))
        #expect(!model.isAnyFeatureUnasked)
    }

    @Test(arguments: [
        (AIConsent.notAsked, AIConsent.notAsked, AIConsent.notAsked, false),
        (.declined, .notAsked, .notAsked, false),
        (.declined, .allowed, .notAsked, false),
        (.allowed, .notAsked, .allowed, true),
        (.allowed, .allowed, .notAsked, true),
        (.allowed, .declined, .notAsked, true),
        (.allowed, .notAsked, .notAsked, true),
        (.allowed, .allowed, .allowed, false),
        (.allowed, .declined, .declined, false),
        (.allowed, .allowed, .declined, false),
    ])
    @MainActor func unansweredFeaturesNeedClaudeAllowed(
        claude: AIConsent,
        chat: AIConsent,
        studio: AIConsent,
        expected: Bool
    ) {
        let model = AIConsentModel(store: ConsentBox(claude, chat: chat, studio: studio))
        #expect(model.hasUnansweredFeatures == expected)
        #expect(model.owedExplanation == (claude == .notAsked ? .firstRun : expected ? .update : nil))
    }

    /// Someone who updated from 1.0: the update's Continue and Not now answer only what was never asked.
    @Test @MainActor func theUpdateAnswersOnlyWhatWasNeverAsked() {
        let yes = ConsentBox(.allowed, chat: .declined, studio: .notAsked)
        AIConsentModel(store: yes).answerUnasked(allowed: true)
        #expect((yes.value, yes.chat, yes.studio) == (.allowed, .declined, .allowed))

        let no = ConsentBox(.allowed, chat: .notAsked, studio: .allowed)
        let model = AIConsentModel(store: no)
        model.answerUnasked(allowed: false)
        #expect((no.value, no.chat, no.studio) == (.allowed, .declined, .allowed))
        #expect(!model.chatMaySend)
        #expect(model.studioMaySend)
        #expect(model.owedExplanation == nil)
    }

    /// The update's Continue sends the photos that waited for studio photos; a Continue that leaves them off doesn't.
    @Test @MainActor func theUpdatesContinueLetsWaitingStudioPhotosGo() {
        let waiting = AIConsentModel(store: ConsentBox(.allowed, chat: .allowed, studio: .notAsked))
        #expect(waiting.turnsOnStudio { $0.answerUnasked(allowed: true) })

        let refused = AIConsentModel(store: ConsentBox(.allowed, chat: .notAsked, studio: .declined))
        #expect(!refused.turnsOnStudio { $0.answerUnasked(allowed: true) })

        let fresh = AIConsentModel(store: ConsentBox(.notAsked))
        #expect(fresh.turnsOnStudio { $0.turnOn() })
    }

    /// Through the stored keys: the earlier studio key's yes still reads as never asked, so Continue turns studio
    /// photos on; its no is kept as a no.
    @Test @MainActor func theEarlierStudioAnswerAfterContinue() {
        let suite = "AIConsentTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)
        let store = UserDefaultsAIConsent(suiteName: suite)

        defaults?.set(AIConsent.allowed.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        #expect(store.readStudio() == .notAsked)
        AIConsentModel(store: store).turnOn()
        #expect(store.readStudio() == .allowed)

        defaults?.removeObject(forKey: UserDefaultsAIConsent.studioKey)
        defaults?.set(AIConsent.declined.rawValue, forKey: UserDefaultsAIConsent.earlierStudioKey)
        #expect(store.readStudio() == .declined)
        AIConsentModel(store: store).turnOn()
        #expect(store.readStudio() == .declined)
        #expect(!store.studioMaySend)
    }

    /// Someone who allowed Claude in 1.0 and is sent back to onboarding's AI step: it shows the update's version, and
    /// its "Not now" keeps Claude on and answers only what was never asked (Codex review, 2026-12-10).
    @Test @MainActor func onboardingsAIStepShowsTheUpdateToSomeoneWhoAllowedClaude() {
        #expect(AIExplanation.onOnboarding(owed: .update) == .update)
        #expect(AIExplanation.onOnboarding(owed: .firstRun) == .firstRun)
        #expect(AIExplanation.onOnboarding(owed: nil) == .firstRun)

        let store = ConsentBox(.allowed)
        let model = AIConsentModel(store: store)
        model.decline(AIExplanation.onOnboarding(owed: model.owedExplanation))
        #expect((store.value, store.chat, store.studio) == (.allowed, .declined, .declined))
    }

    @Test @MainActor func eachVersionsButtonsDoWhatTheySay() {
        let firstYes = ConsentBox(.notAsked, chat: .declined)
        AIConsentModel(store: firstYes).accept(.firstRun)
        #expect((firstYes.value, firstYes.chat, firstYes.studio) == (.allowed, .declined, .allowed))

        let firstNo = ConsentBox(.notAsked)
        AIConsentModel(store: firstNo).decline(.firstRun)
        #expect((firstNo.value, firstNo.chat, firstNo.studio) == (.declined, .notAsked, .notAsked))

        let updateYes = ConsentBox(.allowed, chat: .declined)
        AIConsentModel(store: updateYes).accept(.update)
        #expect((updateYes.value, updateYes.chat, updateYes.studio) == (.allowed, .declined, .allowed))

        let updateNo = ConsentBox(.allowed, studio: .allowed)
        AIConsentModel(store: updateNo).decline(.update)
        #expect((updateNo.value, updateNo.chat, updateNo.studio) == (.allowed, .declined, .allowed))
    }
}
