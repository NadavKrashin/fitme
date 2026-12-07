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
/// may show them), so it asks again, also of people who allowed Claude. Studio photos send photos of clothes to
/// another company's AI (Google's), so they have their own permission too, whatever the answer about Claude.
protocol AIConsentStoring: Sendable {
    func read() -> AIConsent
    func write(_ consent: AIConsent)
    func readChat() -> AIConsent
    func writeChat(_ consent: AIConsent)
    func readStudio() -> AIConsent
    func writeStudio(_ consent: AIConsent)
}

extension AIConsentStoring {
    /// A studio photo is drawn from the piece Claude found in the photo (its box), so it needs Claude on as well as
    /// its own yes. Every studio send checks this.
    var studioMaySend: Bool {
        read() == .allowed && readStudio() == .allowed
    }
}

/// The choice in UserDefaults (the standard suite unless a test passes its own).
struct UserDefaultsAIConsent: AIConsentStoring {
    static let key = "aiConsent"
    static let chatKey = "chatConsent"
    /// The studio answer under the question that names the Claude check (2026-12-05). A new key, so an answer to the
    /// question before it isn't taken for one to this.
    static let studioKey = "studioConsentWithCheck"
    /// The answer to the studio question before the Claude check: a no stays a no, a yes is asked again.
    static let earlierStudioKey = "studioConsent"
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

    func readStudio() -> AIConsent {
        if let answer = defaults.string(forKey: Self.studioKey).flatMap(AIConsent.init(rawValue:)) {
            return answer
        }
        return defaults.string(forKey: Self.earlierStudioKey) == AIConsent.declined.rawValue ? .declined : .notAsked
    }

    func writeStudio(_ consent: AIConsent) {
        defaults.set(consent.rawValue, forKey: Self.studioKey)
        // An older build reads only the earlier key: a no given here must stop it sending too, if it's installed over
        // this one. A yes isn't copied there: it was given to this build's question.
        if consent == .declined {
            defaults.set(consent.rawValue, forKey: Self.earlierStudioKey)
        }
    }
}

/// The choices as the UI sees them: Claude asked once on first launch, the chat the first time it's opened, studio
/// photos the first time photos are added; all changeable in Settings.
@MainActor
@Observable
final class AIConsentModel {
    private(set) var consent: AIConsent
    /// Kept when Claude is turned off, so turning it on again brings the chat back as it was.
    private(set) var chatConsent: AIConsent
    private(set) var studioConsent: AIConsent
    private let store: any AIConsentStoring

    init(store: any AIConsentStoring) {
        self.store = store
        consent = store.read()
        chatConsent = store.readChat()
        studioConsent = store.readStudio()
    }

    var isStudioAllowed: Bool {
        studioConsent == .allowed
    }

    /// Claude on, and studio photos allowed (see `AIConsentStoring.studioMaySend`).
    var studioMaySend: Bool {
        isAllowed && isStudioAllowed
    }

    /// The studio question, asked only once Claude is on: without Claude there's nothing to draw from.
    var shouldAskStudio: Bool {
        isAllowed && isStudioQuestionOpen
    }

    /// The studio question, still to be asked.
    var isStudioQuestionOpen: Bool {
        studioConsent == .notAsked
    }

    func answerStudio(allowed: Bool) {
        studioConsent = allowed ? .allowed : .declined
        store.writeStudio(studioConsent)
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

    /// Gives `answer` (a switch turned in Settings), and says whether it let studio photos be sent where they couldn't
    /// be before: the studio switch on, or Claude on again with studio photos allowed. The photos that waited for it
    /// go then, as they do when the question is answered yes.
    func turnsOnStudio(answering answer: (AIConsentModel) -> Void) -> Bool {
        let couldSend = studioMaySend
        answer(self)
        return !couldSend && studioMaySend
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
