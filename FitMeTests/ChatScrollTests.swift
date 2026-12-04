import CoreGraphics
import Foundation
import Testing
@testable import FitMe

/// What the conversation does after a change: to its end, to the start of an answer, or nothing.
struct ChatScrollTests {
    private let question = UUID()
    private let answer = UUID()

    /// By default two messages, the last the stylist's answer.
    private func state(
        _ count: Int = 2,
        last: UUID?? = nil,
        isAnswer: Bool = true,
        waiting: Bool = false,
        failure: ChatFailure? = nil,
        viewport: CGFloat = 600
    ) -> ChatScroll.State {
        ChatScroll.State(
            messageCount: count,
            lastMessage: last ?? answer,
            lastIsAnswer: isAnswer,
            isWaiting: waiting,
            failure: failure,
            viewport: viewport
        )
    }

    @Test func anAnswerArrivingGoesToItsStart() {
        // The answer lands in the same update that ends the waiting row: the answer decides.
        let waiting = state(1, last: question, isAnswer: false, waiting: true)
        let answered = state(2, last: answer, isAnswer: true, waiting: false)
        #expect(ChatScroll.after(waiting, answered, hasSettled: true) == .toAnswer(answer))
    }

    @Test func theUsersMessageTheThinkingRowAndAFailureGoToTheEnd() {
        let before = state(2)
        let sent = state(3, last: question, isAnswer: false)
        #expect(ChatScroll.after(before, sent, hasSettled: true) == .toEnd(animated: true))

        let thinking = state(3, last: question, isAnswer: false, waiting: true)
        #expect(ChatScroll.after(sent, thinking, hasSettled: true) == .toEnd(animated: true))

        let failed = state(3, last: question, isAnswer: false, failure: .busy)
        #expect(ChatScroll.after(thinking, failed, hasSettled: true) == .toEnd(animated: true))

        // Only the failure line changes: the same pending message, now not saved.
        let pending = state(3, last: question, isAnswer: false)
        let notSaved = state(3, last: question, isAnswer: false, failure: .notSaved)
        #expect(ChatScroll.after(pending, notSaved, hasSettled: true) == .toEnd(animated: true))
    }

    @Test func lessRoomKeepsTheEndInView() {
        // The keyboard opening, or the bar growing with a second line or a photo.
        #expect(ChatScroll.after(state(viewport: 600), state(viewport: 300), hasSettled: true)
            == .toEnd(animated: false))
    }

    @Test func moreRoomWhileOpeningGoesToTheEnd() {
        // The first measurement, then the tab bar hiding after the first layout.
        #expect(ChatScroll.after(state(viewport: 0), state(viewport: 560), hasSettled: false)
            == .toEnd(animated: false))
        #expect(ChatScroll.after(state(viewport: 560), state(viewport: 640), hasSettled: false)
            == .toEnd(animated: false))
    }

    /// Reopened with a photo attached, scrolled up to read, the photo removed: the room grows, but the conversation
    /// was touched since it opened, so it stays where the reader is.
    @Test func moreRoomAfterATouchMovesNothing() {
        #expect(ChatScroll.after(state(viewport: 480), state(viewport: 560), hasSettled: true) == .stay)
    }

    /// The keyboard going down gives room back: someone reading an older message stays there.
    @Test func roomGivenBackMovesNothing() {
        #expect(ChatScroll.after(state(viewport: 300), state(viewport: 600), hasSettled: true) == .stay)
    }

    @Test func nothingChangedMovesNothing() {
        #expect(ChatScroll.after(state(), state(), hasSettled: true) == .stay)
    }

    @Test func aRemovedMessageOrANewChatGoesToTheEnd() {
        let pending = state(3, last: question, isAnswer: false, failure: .busy)
        #expect(ChatScroll.after(pending, state(2), hasSettled: true) == .toEnd(animated: true))
        let empty = state(0, last: .some(nil), isAnswer: false)
        #expect(ChatScroll.after(state(2), empty, hasSettled: true) == .toEnd(animated: true))
    }
}
