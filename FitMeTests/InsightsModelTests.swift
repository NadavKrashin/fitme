import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

@MainActor
struct InsightsModelTests {
    let now = Date(timeIntervalSince1970: 1_793_966_400)
    let day: TimeInterval = 86400

    private func record(_ id: String, addedDaysAgo: Double, wornDaysAgo: Double?) -> ItemRecord {
        let item = Item(id: id, name: id, category: .top, colors: [ItemColor(hex: "#F5F5F2")], formality: 2, warmth: 1)
        let record = ItemRecord(item: item, addedAt: now.addingTimeInterval(-addedDaysAgo * day))
        record.lastWorn = wornDaysAgo.map { now.addingTimeInterval(-$0 * day) }
        return record
    }

    @Test func restingListsNeverWornThenLongestUnworn() {
        let records = [
            record("recent", addedDaysAgo: 100, wornDaysAgo: 3),
            record("long ago", addedDaysAgo: 200, wornDaysAgo: 150),
            record("a while", addedDaysAgo: 200, wornDaysAgo: 70),
            record("never", addedDaysAgo: 30, wornDaysAgo: nil),
            record("just bought", addedDaysAgo: 2, wornDaysAgo: nil),
        ]

        let resting = InsightsModel.resting(records, now: now, calendar: TripFixtures.calendar)

        #expect(resting.map(\.itemID) == ["never", "long ago", "a while"])
    }

    @Test func analyzesTheDemoCloset() async throws {
        let model = InsightsModel(analyzer: ClosetAnalyzer())

        try await model.analyze(DemoCloset.items())

        guard case let .analyzed(insights) = model.state else {
            Issue.record("expected an analysis, got \(model.state)")
            return
        }
        #expect(insights.totalLooks > 100)
        // Looks are made of clothes and shoes; bags, hats, scarves and belts aren't counted.
        #expect(try insights.looksByItem.count == DemoCloset.items().count { $0.category.isCore })
    }

    /// A few of each kind of clothes and shoes from the demo closet, in a set order: quick to analyze.
    private func smallCloset() throws -> [Item] {
        let core = try DemoCloset.items().filter(\.category.isCore)
        return Dictionary(grouping: core, by: \.category).values.flatMap { $0.prefix(4) }.sorted { $0.id < $1.id }
    }

    private func insights(_ model: InsightsModel) -> ClosetInsights? {
        guard case let .analyzed(insights) = model.state else { return nil }
        return insights
    }

    /// Coming back to Insights from a piece asks again. With the closet unchanged, nothing is worked out and the
    /// screen isn't touched: dropping to the spinner and back blanked the page and lost the scroll position.
    @Test func theSameClosetIsNotAnalyzedAgain() async throws {
        let held = HeldAnalysis()
        let model = InsightsModel(analysis: held.analysis)
        let closet = try smallCloset()
        // Two, so that if a second analysis did run, the test fails instead of waiting at the gate.
        held.release(2)
        await model.analyze(closet)

        let touched = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = model.state } onChange: { touched.withLock { $0 = true } }
        await model.analyze(closet)

        #expect(held.calls == 1)
        #expect(!touched.withLock { $0 })
        #expect(insights(model) != nil)

        // The same pieces in another order: two with the same name can come back from the store either way round.
        await model.analyze(closet.reversed())
        #expect(held.calls == 1)
    }

    /// A renamed piece changes no count, so the new insights compare equal to the old ones (`Item ==` is identity);
    /// the screen must still hear of them, or a suggestion's example outfit keeps the old name.
    @Test func aRenameIsAnnounced() async throws {
        let held = HeldAnalysis()
        let model = InsightsModel(analysis: held.analysis)
        var closet = try smallCloset()
        held.release(2)
        await model.analyze(closet)
        let before = try #require(insights(model))

        let touched = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking { _ = model.state } onChange: { touched.withLock { $0 = true } }
        closet[0].name += " (old)"
        await model.analyze(closet)

        #expect(held.calls == 2)
        #expect(insights(model) == before)
        #expect(touched.withLock { $0 })
    }

    /// A piece edited on its details screen is the same piece by `==`; the insights still follow the edit. Wearing
    /// one counts too: how recently a piece was worn moves its outfits up or down.
    @Test func anEditedOrWornPieceIsAnalyzedAgain() async throws {
        let held = HeldAnalysis()
        let model = InsightsModel(analysis: held.analysis)
        var closet = try smallCloset()
        held.release(3)
        await model.analyze(closet)

        let index = try #require(closet.firstIndex { $0.category == .top })
        closet[index].formality = closet[index].formality == 5 ? 1 : 5
        await model.analyze(closet)
        #expect(held.calls == 2)

        closet[index].lastWorn = .now
        await model.analyze(closet)
        #expect(held.calls == 3)
    }

    /// A changed closet is analyzed again, and the last insights stay on screen until the new ones are ready.
    @Test func aChangedClosetKeepsTheLastInsightsUntilTheNewOnes() async throws {
        let held = HeldAnalysis()
        let model = InsightsModel(analysis: held.analysis)
        let closet = try smallCloset()
        var started = held.started.makeAsyncIterator()
        held.release()
        await model.analyze(closet)
        _ = await started.next()
        let first = try #require(insights(model))

        let smaller = Array(closet.dropLast(4))
        let next = Task { await model.analyze(smaller) }
        _ = await started.next()
        #expect(insights(model) == first)
        #expect(model.isRefreshing)

        held.release()
        await next.value
        #expect(try #require(insights(model)).looksByItem.count < first.looksByItem.count)
        #expect(!model.isRefreshing)
    }

    /// An analysis that comes back after a newer one started is dropped, whatever closet it was for.
    @Test func anOlderAnalysisFinishingLastIsDropped() async throws {
        let held = HeldAnalysis()
        let model = InsightsModel(analysis: held.analysis)
        let closet = try smallCloset()
        let smaller = Array(closet.dropLast(4))
        var started = held.started.makeAsyncIterator()

        let older = Task { await model.analyze(closet) }
        _ = await started.next()
        let newer = Task { await model.analyze(smaller) }
        _ = await started.next()
        held.release(newest: true)
        await newer.value
        let shown = try #require(insights(model))
        held.release()
        await older.value

        #expect(insights(model) == shown)
        #expect(shown.looksByItem.count == smaller.count)
    }

    @Test func forgettingWhatWasLearnedKeepsSavedOutfits() throws {
        let container = try Persistence.makeInMemoryContainer()
        let recorder = FeedbackRecorder(context: container.mainContext)
        let outfit = try Outfit(items: Array(DemoCloset.items().prefix(2)))
        recorder.record(.liked, for: outfit)
        recorder.saveOutfit(outfit, occasion: .casual)

        recorder.resetLearning()

        #expect(recorder.profile().isEmpty)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<SavedOutfit>()) == 1)
    }
}

/// The real analysis, counted and held at its start until the test lets it through.
private final class HeldAnalysis: Sendable {
    private struct Gate {
        var permits = 0
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let gate = OSAllocatedUnfairLock(initialState: Gate())
    private let count = OSAllocatedUnfairLock(initialState: 0)
    /// One element for each analysis that has started and is waiting at the gate, or has passed it.
    let started: AsyncStream<Void>
    private let start: AsyncStream<Void>.Continuation

    init() {
        (started, start) = AsyncStream.makeStream()
    }

    var calls: Int {
        count.withLock { $0 }
    }

    /// Lets analyses through: the oldest waiting, or the newest, or the next ones to come.
    func release(_ times: Int = 1, newest: Bool = false) {
        for _ in 0 ..< times {
            let waiting = gate.withLock { gate -> CheckedContinuation<Void, Never>? in
                guard !gate.waiting.isEmpty else {
                    gate.permits += 1
                    return nil
                }
                return newest ? gate.waiting.removeLast() : gate.waiting.removeFirst()
            }
            waiting?.resume()
        }
    }

    var analysis: InsightsModel.Analysis {
        { [self] closet, wardrobe in
            count.withLock { $0 += 1 }
            await withCheckedContinuation { continuation in
                let passes = gate.withLock { gate in
                    guard gate.permits == 0 else {
                        gate.permits -= 1
                        return true
                    }
                    gate.waiting.append(continuation)
                    return false
                }
                start.yield()
                if passes {
                    continuation.resume()
                }
            }
            return ClosetAnalyzer().analyze(closet, wardrobe: wardrobe)
        }
    }
}
