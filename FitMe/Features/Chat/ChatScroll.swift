import CoreGraphics
import Foundation

/// Where the conversation should scroll after something changed. One decision per update: an answer arriving changes
/// the messages and the waiting row together, and two scrolls started at once left the view at a wrong offset.
enum ChatScroll: Equatable {
    case stay
    /// The end of the conversation: the user's own message, "The stylist is thinking…", a failure line, or less room.
    case toEnd(animated: Bool)
    /// The first line of the stylist's answer at the top, to be read from its start down through its cards.
    case toAnswer(UUID)

    /// What the view shows that can move its end.
    struct State: Equatable {
        let messageCount: Int
        let lastMessage: UUID?
        let lastIsAnswer: Bool
        let isWaiting: Bool
        let failure: ChatFailure?
        /// The height the conversation has to show in.
        let viewport: CGFloat
    }

    /// Rows first. Then the room: less of it (the keyboard opening, the bar growing) keeps the end in view; more of it
    /// only while the screen is still opening (the tab bar hides after the first layout). Room that comes back later
    /// (the keyboard going down, a photo removed from the bar) moves nothing: someone who scrolled up to read stays
    /// where they are.
    /// - Parameter hasSettled: whether, since the screen appeared, the room has shrunk or the user has touched the
    ///   conversation. Before either, more room is the screen opening; after, it is room given back.
    static func after(_ old: State, _ new: State, hasSettled: Bool) -> ChatScroll {
        let rowsChanged = old.messageCount != new.messageCount || old.lastMessage != new.lastMessage
            || old.isWaiting != new.isWaiting || old.failure != new.failure
        if rowsChanged {
            if new.messageCount > old.messageCount, new.lastIsAnswer, let answer = new.lastMessage {
                return .toAnswer(answer)
            }
            return .toEnd(animated: true)
        }
        if new.viewport < old.viewport || (new.viewport > old.viewport && !hasSettled) {
            return .toEnd(animated: false)
        }
        return .stay
    }
}
