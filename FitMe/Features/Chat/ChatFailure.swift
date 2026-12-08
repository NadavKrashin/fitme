import Foundation

/// Why a chat message wasn't answered, or a photo wasn't attached, in the chat's own words: the chat isn't tagging,
/// so `ClaudeError.userMessage` ("tag by hand") doesn't fit here.
enum ChatFailure: Equatable {
    case allowanceUsed
    case atCapacity
    case paused
    case unverified
    /// The proxy doesn't know the chat yet: it answers "Unknown feature." until it's deployed with it.
    case notSwitchedOn
    case busy
    case declined
    case unreadable
    case missingKey
    case unavailable
    /// Claude was turned off while the message was on its way.
    case claudeOff
    case offline
    case tooLong
    case unusablePhoto
    /// More than one of the photos picked together couldn't be used.
    case unusablePhotos
    /// The proxy won't take the message's photos together (too many, or too large), however often it's sent.
    case photosTooLarge
    /// The app closed while the message waited for its answer.
    case notSent
    /// The answer, or the message, couldn't be stored.
    case notSaved
    case other

    init(_ error: any Error) {
        switch error {
        case let error as ClaudeError where Self.photosRefused(error): self = .photosTooLarge
        case let error as ClaudeError: self = Self.from(error)
        case is URLError: self = .offline
        case StylistChatError.messageTooLong: self = .tooLong
        case StylistChatError.unreadableAnswer: self = .unreadable
        case is ImagePipelineError: self = .unusablePhoto
        default: self = .other
        }
    }

    private static func from(_ error: ClaudeError) -> ChatFailure {
        switch error {
        case .api(_, "allowance_exceeded"?, _): .allowanceUsed
        case .api(_, "daily_cap"?, _): .atCapacity
        case .api(_, "ai_paused"?, _): .paused
        case .api(_, "attestation_failed"?, _), .api(_, "attestation_required"?, _): .unverified
        case let .api(400, _, message?) where message.localizedCaseInsensitiveContains("unknown feature"):
            .notSwitchedOn
        case .api where error.isRetryable: .busy
        case .refusal: .declined
        case .truncated, .noTextOutput, .invalidResponse: .unreadable
        case .missingAPIKey: .missingKey
        case .unavailable: .unavailable
        case .consentNeeded: .claudeOff
        case .api: .other
        }
    }

    /// The proxy's answers for a chat request it will never take because of its photos (`handler.ts`,
    /// `validate.ts`): a body over its cap (413), more photos than it allows, or one over its size. A message the app
    /// built can't otherwise be any of these.
    private static func photosRefused(_ error: ClaudeError) -> Bool {
        guard case let .api(status, _, message) = error else { return false }
        if status == 413 {
            return true
        }
        guard status == 400, let message else { return false }
        return ["too many images", "content must be text or a base64 JPEG"].contains {
            message.localizedCaseInsensitiveContains($0)
        }
    }

    /// Whether sending the same message again can help. Only a refusal, a message too long and photos too large
    /// need a different message; everything else can pass later without changing one (the 1st arrives, a key is
    /// added, Claude is turned on).
    var canRetry: Bool {
        switch self {
        case .declined, .tooLong, .photosTooLarge: false
        default: true
        }
    }

    var message: String {
        switch self {
        case .allowanceUsed: "You've used this month's stylist chats. They start again on the 1st."
        case .atCapacity: "FitMe's AI is at capacity for today. Try again tomorrow."
        case .paused: "FitMe's AI is paused for now. Try again later."
        case .unverified: "This copy of FitMe couldn't be verified, so the chat isn't available on it."
        case .notSwitchedOn: "The chat isn't switched on yet. Try again later."
        case .busy: "The stylist is busy right now. Try again in a moment."
        case .declined: "The stylist couldn't answer that. Try wording it differently."
        case .unreadable: "The stylist's answer couldn't be read. Try again."
        case .missingKey: "Add your Claude API key in Settings to chat."
        case .unavailable: "The chat isn't set up in this version of FitMe."
        case .claudeOff: "Claude is off. Turn it on in Settings to chat."
        case .offline: "Couldn't reach the stylist. Check your connection, then try again."
        case .tooLong: "That message is too long. Shorten it and send again."
        case .unusablePhoto: "Couldn't use that photo. Try another one."
        case .unusablePhotos: "Couldn't use some of the photos you picked. Try others."
        case .photosTooLarge: "Those photos are too large to send together. Remove this message and send fewer."
        case .notSent: "This message wasn't sent."
        case .notSaved: "Couldn't save the conversation. Your iPhone may be out of space."
        case .other: "Something went wrong. Try again."
        }
    }
}
