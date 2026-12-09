import DeviceCheck
import Foundation
import os

// MARK: Why Claude couldn't read it

extension StoreCheckModel {
    /// A 401 opens Settings only with the owner's own key, the one thing there it could be. Through FitMe's proxy it's
    /// App Attest or the proxy's own key, and Settings has nothing to change.
    static func notRead(_ error: any Error, access: ClaudeAccessKind) -> NotRead {
        let opensSettings = switch error {
        case ClaudeError.consentNeeded, ClaudeError.missingAPIKey: true
        case let ClaudeError.api(401, type, _):
            access == .ownKey && !ClaudeError.attestationFailures.contains(type ?? "")
        default: false
        }
        let canRetry = switch error {
        case let error as ClaudeError:
            error.isRetryable || [.truncated, .noTextOutput, .invalidResponse].contains(error)
        default:
            true
        }
        return NotRead(
            message: message(for: error, access: access),
            opensSettings: opensSettings,
            canRetry: canRetry
        )
    }

    /// The words capture uses for the same failures, with this screen's way out (filling in the details) where
    /// capture says to tag by hand.
    static func message(for error: any Error, access: ClaudeAccessKind) -> String {
        switch error {
        case let error as ClaudeError:
            return message(for: error, access: access)
        case is URLError:
            return "Couldn't reach Claude. Check your connection, then try again."
        case TaggingError.invalidTags, is DCError:
            return CaptureModel.message(for: error)
        default:
            Logger.storeCheck.error("Reading a store photo failed: \(summary(of: error), privacy: .public)")
            return "Couldn't read the piece (\(summary(of: error))). Try again or fill in the details yourself."
        }
    }

    private static func message(for error: ClaudeError, access: ClaudeAccessKind) -> String {
        let yourself = "fill in the details yourself"
        return switch error {
        // Not a key the owner could fix: the proxy's own, rejected upstream. App Attest's are worded below.
        case let .api(401, type, _) where access != .ownKey && !ClaudeError.attestationFailures.contains(type ?? ""):
            "Claude isn't available right now. You can still \(yourself)."
        case .unavailable: "Claude isn't set up in this version of FitMe. You can still \(yourself)."
        case .consentNeeded: "Claude is off. Turn it on in Settings, or \(yourself)."
        case .api(_, "allowance_exceeded"?, _):
            "You've used this month's AI allowance. It resets on the 1st; you can still \(yourself)."
        case .api(_, "ai_paused"?, _): "FitMe's AI features are paused for now. You can still \(yourself)."
        case .api(_, "daily_cap"?, _): "FitMe's AI is at capacity for today. Try again tomorrow, or \(yourself)."
        case .refusal: "Claude declined to describe this photo. Fill in the details yourself."
        default: error.userMessage
        }
    }
}
