import Foundation

/// How this build reaches Claude, for Settings to explain.
enum ClaudeAccessKind: Sendable {
    /// Through FitMe's proxy; nothing to set up.
    case proxy
    /// Straight to Anthropic with the user's own API key (Debug and Staging builds without a proxy).
    case ownKey
    /// A production build without a proxy configured.
    case unavailable

    static func choose(proxyURL: URL?, environment: AppEnvironment) -> ClaudeAccessKind {
        if proxyURL != nil {
            return .proxy
        }
        return environment == .production ? .unavailable : .ownKey
    }
}
