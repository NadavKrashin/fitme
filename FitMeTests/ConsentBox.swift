@testable import FitMe

/// The permissions in memory: Claude's and the chat's.
final class ConsentBox: AIConsentStoring, @unchecked Sendable {
    // Unchecked: tests touch it from one task at a time.
    var value: AIConsent
    var chat: AIConsent

    init(_ value: AIConsent, chat: AIConsent = .notAsked) {
        self.value = value
        self.chat = chat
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
}
