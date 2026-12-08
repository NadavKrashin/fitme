import Foundation
import os
@testable import FitMe

/// A stylist that records what it was asked and answers in turn (or "Sure." once its answers run out). Held, it
/// waits at a gate until released, so a test can act while an answer is on its way.
final class HeldStylistChat: StylistChat, Sendable {
    struct Call {
        let message: String
        let photos: [Data]
        let history: [ChatExchange]
        let brief: ChatBrief
    }

    private struct State {
        var calls: [Call] = []
        var answers: [Result<ChatReply, ClaudeError>]
        var isHeld: Bool
        var waiting: [CheckedContinuation<Void, Never>] = []
        /// Each waits for this many calls to have started.
        var callWaiters: [(calls: Int, continuation: CheckedContinuation<Void, Never>)] = []
        /// For each call, whether its task was cancelled by the time it was let through.
        var cancelled: [Bool] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(answers: [Result<ChatReply, ClaudeError>] = [], held: Bool = false) {
        state = OSAllocatedUnfairLock(uncheckedState: State(answers: answers, isHeld: held))
    }

    var calls: [Call] {
        state.withLockUnchecked { $0.calls }
    }

    var cancelled: [Bool] {
        state.withLockUnchecked { $0.cancelled }
    }

    /// Returns once `count` calls have started (and are waiting at the gate, if held).
    func waitForCall(_ count: Int = 1) async {
        await withCheckedContinuation { continuation in
            let started = state.withLockUnchecked { state -> Bool in
                guard state.calls.count < count else { return true }
                state.callWaiters.append((count, continuation))
                return false
            }
            if started {
                continuation.resume()
            }
        }
    }

    /// Lets every held call through, and settles anyone still waiting for a call: a test ends with nothing
    /// suspended.
    func release() {
        let (waiting, callWaiters) = state.withLockUnchecked { state in
            state.isHeld = false
            defer {
                state.waiting = []
                state.callWaiters = []
            }
            return (state.waiting, state.callWaiters.map(\.continuation))
        }
        waiting.forEach { $0.resume() }
        callWaiters.forEach { $0.resume() }
    }

    func reply(
        to message: String,
        photos: [Data],
        history: [ChatExchange],
        brief: ChatBrief
    ) async throws -> ChatReply {
        await withCheckedContinuation { continuation in
            let (passes, reached) = state.withLockUnchecked { state in
                state.calls.append(Call(message: message, photos: photos, history: history, brief: brief))
                if state.isHeld {
                    state.waiting.append(continuation)
                }
                let count = state.calls.count
                let reached = state.callWaiters.filter { $0.calls <= count }.map(\.continuation)
                state.callWaiters.removeAll { $0.calls <= count }
                return (!state.isHeld, reached)
            }
            reached.forEach { $0.resume() }
            if passes {
                continuation.resume()
            }
        }
        let isCancelled = Task.isCancelled
        let answer = state.withLockUnchecked { state in
            state.cancelled.append(isCancelled)
            return state.answers.isEmpty ? nil : state.answers.removeFirst()
        }
        try Task.checkCancellation()
        return try answer?.get() ?? ChatReply(text: "Sure.", photoDescription: nil, outfits: [])
    }
}
