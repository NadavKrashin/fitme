import Foundation
import Observation

/// Whether the user lets FitMe send photos and closet details to Claude, Anthropic's AI. App Review guideline
/// 5.1.2(i): apps must say what personal data goes to a third-party AI, and get permission before sending it.
enum AIConsent: String, Sendable {
    case notAsked
    case allowed
    case declined
}

/// The general permission, and the stylist chat's own: the chat sends more (what the user writes, and photos that
/// may show them), so it asks again, also of people who allowed Claude.
protocol AIConsentStoring: Sendable {
    func read() -> AIConsent
    func write(_ consent: AIConsent)
    func readChat() -> AIConsent
    func writeChat(_ consent: AIConsent)
}

/// The choice in UserDefaults (the standard suite unless a test passes its own).
struct UserDefaultsAIConsent: AIConsentStoring {
    static let key = "aiConsent"
    static let chatKey = "chatConsent"
    var suiteName: String?

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func read() -> AIConsent {
        defaults.string(forKey: Self.key).flatMap(AIConsent.init(rawValue:)) ?? .notAsked
    }

    func write(_ consent: AIConsent) {
        defaults.set(consent.rawValue, forKey: Self.key)
    }

    func readChat() -> AIConsent {
        defaults.string(forKey: Self.chatKey).flatMap(AIConsent.init(rawValue:)) ?? .notAsked
    }

    func writeChat(_ consent: AIConsent) {
        defaults.set(consent.rawValue, forKey: Self.chatKey)
    }
}

/// The choices as the UI sees them: Claude asked once on first launch, the chat the first time it's opened; both
/// changeable in Settings.
@MainActor
@Observable
final class AIConsentModel {
    private(set) var consent: AIConsent
    /// Kept when Claude is turned off, so turning it on again brings the chat back as it was.
    private(set) var chatConsent: AIConsent
    private let store: any AIConsentStoring

    init(store: any AIConsentStoring) {
        self.store = store
        consent = store.read()
        chatConsent = store.readChat()
    }

    /// Whether the chat may send: Claude on, and the chat allowed. `ConsentGatedAccess` checks only the first, so
    /// the chat checks this before it sends.
    var chatMaySend: Bool {
        isAllowed && chatConsent == .allowed
    }

    /// The chat's question, still to be asked.
    var isChatQuestionOpen: Bool {
        chatConsent == .notAsked
    }

    func answerChat(allowed: Bool) {
        chatConsent = allowed ? .allowed : .declined
        store.writeChat(chatConsent)
    }

    var isAllowed: Bool {
        consent == .allowed
    }

    func answer(allowed: Bool) {
        consent = allowed ? .allowed : .declined
        store.write(consent)
    }
}

/// Lets a Claude request through only once the user has allowed it, whatever route it takes.
struct ConsentGatedAccess: ClaudeAccess {
    let inner: any ClaudeAccess
    let consent: any AIConsentStoring

    var endpoint: URL {
        inner.endpoint
    }

    func headers(for body: Data) async throws -> [String: String] {
        guard consent.read() == .allowed else { throw ClaudeError.consentNeeded }
        return try await inner.headers(for: body)
    }

    func forgetDevice(rejected: [String: String]) async -> Bool {
        await inner.forgetDevice(rejected: rejected)
    }
}

/// Where FitMe's privacy policy and support page live (GitHub Pages, built from `site/`).
enum PrivacyLinks {
    // Statically valid literals; cannot fail.
    static let policy = URL(string: "https://nadavkrashin.github.io/fitme/privacy.html")!
    static let support = URL(string: "https://nadavkrashin.github.io/fitme/support.html")!
}
