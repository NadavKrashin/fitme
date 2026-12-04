@testable import FitMe

/// The permissions in memory: Claude's, the chat's and studio photos'.
final class ConsentBox: AIConsentStoring, @unchecked Sendable {
    // Unchecked: tests touch it from one task at a time.
    var value: AIConsent
    var chat: AIConsent
    var studio: AIConsent

    init(_ value: AIConsent, chat: AIConsent = .notAsked, studio: AIConsent = .notAsked) {
        self.value = value
        self.chat = chat
        self.studio = studio
    }

    func read() -> AIConsent {
        value
    }

    func write(_ consent: AIConsent) {
        value = consent
    }

    func readChat() -> AIConsent {
        chat
    }

    func writeChat(_ consent: AIConsent) {
        chat = consent
    }

    func readStudio() -> AIConsent {
        studio
    }

    func writeStudio(_ consent: AIConsent) {
        studio = consent
    }
}
