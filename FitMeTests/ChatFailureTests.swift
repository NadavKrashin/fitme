import FitEngine
import Foundation
import Testing
@testable import FitMe

/// What the chat says when a message isn't answered: in its own words, and whether waiting can help.
struct ChatFailureTests {
    @Test(arguments: [
        (
            ClaudeError.api(status: 429, type: "allowance_exceeded", message: nil) as any Error,
            "You've used this month's stylist chats. They start again on the 1st."
        ),
        (
            ClaudeError.api(status: 503, type: "daily_cap", message: nil),
            "FitMe's AI is at capacity for today. Try again tomorrow."
        ),
        (
            ClaudeError.api(status: 503, type: "ai_paused", message: nil),
            "FitMe's AI is paused for now. Try again later."
        ),
        (
            ClaudeError.api(status: 401, type: "attestation_failed", message: nil),
            "This copy of FitMe couldn't be verified, so the chat isn't available on it."
        ),
        (
            ClaudeError.api(status: 401, type: "attestation_required", message: nil),
            "This copy of FitMe couldn't be verified, so the chat isn't available on it."
        ),
        (
            ClaudeError.api(status: 400, type: "invalid_request_error", message: "Unknown feature."),
            "The chat isn't switched on yet. Try again later."
        ),
        (
            ClaudeError.api(status: 529, type: "overloaded_error", message: nil),
            "The stylist is busy right now. Try again in a moment."
        ),
        (
            ClaudeError.api(status: 429, type: "rate_limit_error", message: nil),
            "The stylist is busy right now. Try again in a moment."
        ),
        (ClaudeError.refusal(category: nil), "The stylist couldn't answer that. Try wording it differently."),
        (ClaudeError.truncated, "The stylist's answer couldn't be read. Try again."),
        (ClaudeError.invalidResponse, "The stylist's answer couldn't be read. Try again."),
        (ClaudeError.noTextOutput, "The stylist's answer couldn't be read. Try again."),
        (ClaudeError.missingAPIKey, "Add your Claude API key in Settings to chat."),
        (ClaudeError.unavailable, "The chat isn't set up in this version of FitMe."),
        (URLError(.notConnectedToInternet), "Couldn't reach the stylist. Check your connection, then try again."),
        (StylistChatError.messageTooLong, "That message is too long. Shorten it and send again."),
        (ImagePipelineError.unreadableImage, "Couldn't use that photo. Try another one."),
        (
            ClaudeError.api(status: 400, type: "invalid_request_error", message: "Not allowed: text too long."),
            "Something went wrong. Try again."
        ),
        (CocoaError(.fileWriteOutOfSpace), "Something went wrong. Try again."),
    ])
    func eachFailureSaysWhatWentWrong(error: any Error, message: String) {
        #expect(ChatFailure(error).message == message)
    }

    /// An answer that came back but couldn't be used reads to the user like any unreadable answer, and can be sent
    /// again: the reason is for the log.
    @Test(arguments: [
        UnreadableAnswer.notTheSchema(what: "keyNotFound reply at the top", length: 12),
        .nothingToShow(proposed: 2)
    ])
    func anUnusableAnswerReadsAsUnreadable(reason: UnreadableAnswer) {
        let failure = ChatFailure(StylistChatError.unreadableAnswer(reason))
        #expect(failure.message == "The stylist's answer couldn't be read. Try again.")
        #expect(failure.canRetry)
    }

    @Test func claudeTurnedOffMeanwhileSaysSo() {
        #expect(ChatFailure(ClaudeError.consentNeeded).message == "Claude is off. Turn it on in Settings to chat.")
    }

    /// The proxy's answers for photos it will never take together (`validate.ts`, `handler.ts`): sending the same
    /// message again can't help, so Retry isn't offered, and the words say what to do instead.
    @Test(arguments: [
        ClaudeError.api(status: 413, type: "request_too_large", message: "The request is too large."),
        ClaudeError.api(
            status: 400,
            type: "invalid_request_error",
            message: "Not allowed: too many images for chat."
        ),
        ClaudeError.api(
            status: 400,
            type: "invalid_request_error",
            message: "Not allowed: content must be text or a base64 JPEG."
        ),
    ])
    func photosTheProxyWontTakeAreNotRetried(error: ClaudeError) {
        let failure = ChatFailure(error)
        #expect(failure == .photosTooLarge)
        #expect(failure.message == "Those photos are too large to send together. Remove this message and send fewer.")
        #expect(!failure.canRetry)
    }

    @MainActor
    @Test func aPendingMessageWithPhotosTooLargeOffersNoRetry() async throws {
        let container = try Persistence.makeInMemoryContainer()
        let stylist = HeldStylistChat(answers: [
            .failure(.api(status: 413, type: "request_too_large", message: "The request is too large.")),
        ])
        let model = ChatModel(
            context: container.mainContext,
            stylist: stylist,
            consent: AIConsentModel(store: ConsentBox(.allowed, chat: .allowed))
        )
        let brief = ChatBrief(
            closet: [], preferences: StylePreferences(), temperatureFeel: .average,
            temperatureUnit: .celsius, weather: nil, today: Date(timeIntervalSince1970: 1_790_000_000)
        )
        await model.send("Which?", photos: [Data([1]), Data([2])], brief: brief)

        #expect(model.pendingFailure == .photosTooLarge)
        #expect(!model.canRetry)
        await model.retry(brief: brief)
        #expect(stylist.calls.count == 1)
    }

    /// Retry is offered only when sending the same message again can help.
    @Test(arguments: [
        (ChatFailure.declined, false), (.tooLong, false), (.photosTooLarge, false), (.unusablePhotos, true),
        (.allowanceUsed, true), (.unverified, true), (.missingKey, true), (.unavailable, true), (.claudeOff, true),
        (.unusablePhoto, true), (.busy, true), (.offline, true), (.unreadable, true), (.atCapacity, true), (
            .paused,
            true
        ),
        (.notSwitchedOn, true), (.notSent, true), (.notSaved, true), (.other, true),
    ])
    func retryIsOfferedWhenItCanHelp(failure: ChatFailure, canRetry: Bool) {
        #expect(failure.canRetry == canRetry)
    }
}
