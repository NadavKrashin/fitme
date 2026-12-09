import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// What the "Before you buy" suites share: a store, a small closet, and a model whose judging is counted.
@MainActor
protocol StoreCheckTesting {
    var container: ModelContainer { get }
    /// How often a closet's baseline was worked out.
    var baselines: Counter { get }
    /// How often a piece was judged.
    var considered: Counter { get }
}

enum StoreCheckFixtures {
    static let photo = Data("shop photo".utf8)

    /// White tee, beige chinos, white sneakers: quick to judge, and the fake's navy sweater goes with it.
    static let closet = [
        Item(
            id: "tee",
            name: "White tee",
            category: .top,
            colors: [ItemColor(hex: "#F5F5F2")],
            formality: 2,
            warmth: 1
        ),
        Item(
            id: "chinos",
            name: "Beige chinos",
            category: .bottom,
            colors: [ItemColor(hex: "#C8B48F")],
            formality: 3,
            warmth: 2
        ),
        Item(
            id: "sneakers",
            name: "White sneakers",
            category: .shoes,
            colors: [ItemColor(hex: "#F4F4F2")],
            formality: 2,
            warmth: 2
        ),
    ]
}

extension StoreCheckTesting {
    var photo: Data {
        StoreCheckFixtures.photo
    }

    var closet: [Item] {
        StoreCheckFixtures.closet
    }

    func model(
        processor: FakePhotoProcessor = .init(),
        tagger: any TaggingService = FakeTagger(),
        access: ClaudeAccessKind = .proxy,
        consideringGate: Gate? = nil,
        save: @escaping (ModelContext) throws -> Void = { try $0.save() },
        lookUpKept: @escaping StoreCheckModel.KeptLookup = StoreCheckModel.whereKept
    ) -> StoreCheckModel {
        let (analyzer, baselines, considered) = (ClosetAnalyzer(), baselines, considered)
        return StoreCheckModel(
            processor: processor,
            tagger: tagger,
            context: container.mainContext,
            access: access,
            baseline: { closet, wardrobe in
                baselines.add()
                return analyzer.baseline(for: closet, wardrobe: wardrobe)
            },
            consider: { piece, baseline in
                considered.add()
                await consideringGate?.pass()
                return analyzer.consider(piece, baseline: baseline)
            },
            save: save,
            lookUpKept: lookUpKept
        )
    }

    func load(_ data: Data) -> @MainActor () async throws -> Data {
        { data }
    }

    func records() throws -> [ItemRecord] {
        try container.mainContext.fetch(FetchDescriptor<ItemRecord>())
    }

    func drafts() throws -> [CaptureDraft] {
        try container.mainContext.fetch(FetchDescriptor<CaptureDraft>())
    }

    func judgedFit(_ model: StoreCheckModel) -> PurchaseFit? {
        guard case let .judged(.judged(fit)) = model.step else { return nil }
        return fit
    }

    func notRead(_ model: StoreCheckModel) -> StoreCheckModel.NotRead? {
        guard case let .notRead(notRead) = model.step else { return nil }
        return notRead
    }
}

/// A gate async work waits at until a test opens it, counting who arrived: a test can see what's on screen while
/// the work is on its way, without timing.
final class Gate: Sendable {
    private struct State {
        var arrivals = 0
        /// How many more may pass without waiting; nil once open for good.
        var passes: Int? = 0
        var waiting: [CheckedContinuation<Void, Never>] = []
        var arrivalWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    func pass() async {
        await withCheckedContinuation { continuation in
            let (passes, reached) = state.withLockUnchecked { state in
                state.arrivals += 1
                let reached = state.arrivalWaiters.filter { $0.count <= state.arrivals }.map(\.continuation)
                state.arrivalWaiters.removeAll { $0.count <= state.arrivals }
                switch state.passes {
                case nil:
                    return (true, reached)
                case let left? where left > 0:
                    state.passes = left - 1
                    return (true, reached)
                default:
                    state.waiting.append(continuation)
                    return (false, reached)
                }
            }
            reached.forEach { $0.resume() }
            if passes {
                continuation.resume()
            }
        }
    }

    /// Returns once `count` have arrived, whether they passed or wait.
    func waitForArrivals(_ count: Int) async {
        await withCheckedContinuation { continuation in
            let arrived = state.withLockUnchecked { state -> Bool in
                guard state.arrivals < count else { return true }
                state.arrivalWaiters.append((count, continuation))
                return false
            }
            if arrived {
                continuation.resume()
            }
        }
    }

    /// Lets only the last to arrive through: a test can finish newer work before older work.
    func releaseLatest() {
        let latest = state.withLockUnchecked { state in
            state.waiting.popLast()
        }
        latest?.resume()
    }

    /// Lets everyone waiting through, and everyone after; with a count, only that many more after them.
    func open(_ count: Int? = nil) {
        let waiting = state.withLockUnchecked { state in
            state.passes = count
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

/// A tagger that holds every call at a gate until released, records whether its task was cancelled meanwhile, and
/// fails its first calls with `failures`.
final class HeldTagger: TaggingService, Sendable {
    private let gate = Gate()
    private let state: OSAllocatedUnfairLock<(failures: [any Error], cancelled: [Bool])>

    init(failures: [any Error] = []) {
        state = OSAllocatedUnfairLock(uncheckedState: (failures, []))
    }

    var calls: Int {
        state.withLockUnchecked { $0.cancelled.count }
    }

    var cancelled: [Bool] {
        state.withLockUnchecked { $0.cancelled }
    }

    func waitForCall(_ count: Int) async {
        await gate.waitForArrivals(count)
    }

    func release() {
        gate.open()
    }

    func tag(jpeg: Data, listing: String?) async throws -> TaggedPhoto {
        await gate.pass()
        let isCancelled = Task.isCancelled
        let failure = state.withLockUnchecked { state -> (any Error)? in
            state.cancelled.append(isCancelled)
            return state.failures.isEmpty ? nil : state.failures.removeFirst()
        }
        if let failure {
            throw failure
        }
        // Answers even when cancelled, as a request already answered does: the model must drop it itself.
        return try await FakeTagger().tag(jpeg: jpeg, listing: listing)
    }
}
