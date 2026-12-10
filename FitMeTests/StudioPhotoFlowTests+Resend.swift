import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// A drawing the last run lost (the app was closed while it was on its way) is sent again at launch, once: the owner
/// asked that "when a user opens his phone he gets his items".
extension StudioPhotoFlowTests {
    private var source: Data {
        Data("source".utf8) + Data([1])
    }

    private func pendingDraft(status: CaptureDraft.Status = .ready, hasSource: Bool = true, resent: Bool? = nil) throws
        -> CaptureDraft {
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.status = status
        draft.startStudio(phoneCutout: Data("cutout".utf8), source: hasSource ? source : nil)
        draft.studioState = .pending
        draft.studioResent = resent
        container.mainContext.insert(draft)
        try container.mainContext.save()
        return draft
    }

    private func pendingRecord(resent: Bool? = nil) throws -> ItemRecord {
        let record = ItemRecord(
            item: Item(id: "i1", name: "Tee", category: .top, colors: [], formality: 2, warmth: 1),
            cutout: Data("cutout".utf8)
        )
        record.startStudio(phoneCutout: Data("cutout".utf8), source: source)
        record.studioState = .pending
        record.studioResent = resent
        container.mainContext.insert(record)
        try container.mainContext.save()
        return record
    }

    @Test func aDrawingAlreadySentAgainIsNotSentAThirdTime() async throws {
        let draft = try pendingDraft(resent: true)
        let record = try pendingRecord(resent: true)
        let studio = FakeStudio()

        await model(studio: studio).resumePending()

        #expect(studio.requests.isEmpty)
        for piece in [draft, record] as [any StudioPhotoHolding] {
            #expect(piece.studioState == .failed)
            #expect(piece.studioFailureKind == .interrupted)
            #expect(piece.studioResent == nil)
        }
    }

    /// A draft still being processed is processed again, which gives it its own drawing: one send, not two.
    @Test func aDraftStillProcessingGetsOneDrawing() async throws {
        let draft = try pendingDraft(status: .processing)
        let studio = FakeStudio()

        await model(studio: studio).resumePending()

        #expect(studio.requests.count == 1)
        #expect(draft.status == .ready)
        #expect(draft.studioState == .done)
    }

    /// Processing fails again: the draft keeps the photo it had, and `apply` sends that one (as for any retried draft
    /// that had one), once. It isn't left pending.
    @Test func aDraftWhoseProcessingFailsAgainIsNotLeftPending() async throws {
        let draft = try pendingDraft(status: .processing)
        let studio = FakeStudio()

        await model(studio: studio, processor: FakePhotoProcessor(fails: true)).resumePending()

        #expect(draft.status == .failed)
        #expect(studio.requests.map(\.sourceJPEG) == [source])
        #expect(draft.studioState == .done)
    }

    /// With nothing left to draw from, it ends failed: not pending, and nothing sent.
    @Test func aDraftWhoseProcessingFailsWithNothingToDrawFromFails() async throws {
        let draft = try pendingDraft(status: .processing, hasSource: false)
        let studio = FakeStudio()

        await model(studio: studio, processor: FakePhotoProcessor(fails: true)).resumePending()

        #expect(studio.requests.isEmpty)
        #expect(draft.status == .failed)
        #expect(draft.studioState == .failed)
        #expect(draft.studioFailureKind == .interrupted)
    }

    enum CantSend: CaseIterable {
        case noSource
        case noRenderer
        case noPermission
    }

    @Test(arguments: CantSend.allCases)
    func aDrawingThatCantBeSentAgainFails(reason: CantSend) async throws {
        let draft = try pendingDraft(hasSource: reason != .noSource)
        let studio = FakeStudio()

        await model(
            studio: reason == .noRenderer ? nil : studio,
            consent: reason == .noPermission ? .declined : .allowed
        ).resumePending()

        #expect(studio.requests.isEmpty)
        #expect(draft.studioState == .failed)
        #expect(draft.studioFailureKind == .interrupted)
        #expect(draft.studioResent == nil)
    }

    /// The mark is set when the drawing is about to go, and must be on disk then: otherwise a crash while sending
    /// could send again at every launch.
    @Test func theMarkIsOnDiskBeforeTheDrawingIsSent() async throws {
        let draft = try pendingDraft()
        let id = draft.draftID
        let container = container
        let markOnDisk = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let studio = PeekingStudio(inner: FakeStudio()) {
            let saved = await MainActor.run {
                let fresh = ModelContext(container)
                let drafts = try? fresh.fetch(FetchDescriptor<CaptureDraft>(predicate: #Predicate { $0.draftID == id }))
                return drafts?.first?.studioResent
            }
            markOnDisk.withLock { $0 = saved }
        }
        let capture = CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: container.mainContext
        )

        await capture.resumePending()

        #expect(markOnDisk.withLock { $0 } == true)
        #expect(draft.studioState == .done)
    }

    /// A mark that can't be saved stops that drawing only: it fails, and the others still go.
    @Test func whenAMarkCantBeSavedThatDrawingAloneIsntSent() async throws {
        let first = try pendingDraft()
        let second = try pendingDraft()
        let studio = FakeStudio()
        let saves = OSAllocatedUnfairLock(initialState: 0)
        let capture = CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: container.mainContext,
            saveStudio: { context in
                let isFirst = saves.withLock { count in
                    count += 1
                    return count == 1
                }
                if isFirst {
                    throw SaveFailed()
                }
                try context.save()
            }
        )

        await capture.resumePending()

        #expect(studio.requests.count == 1)
        let states = [first, second].map { ($0.studioState, $0.studioFailureKind) }
        #expect(states.contains { $0 == (.done, nil) })
        #expect(states.contains { $0 == (.failed, .interrupted) })
    }

    /// More lost drawings than slots, and the app closed again while the first three are on their way: each now has
    /// an attempt, so the next launch asks for all four again with theirs, which the proxy draws at most once.
    @Test func aDrawingQueuedButNeverSentIsSentAtTheNextLaunch() async throws {
        for _ in 0 ..< 4 {
            _ = try pendingDraft()
        }
        let firstRun = FakeStudio()
        firstRun.hold()
        let resuming = Task { await model(studio: firstRun).resumePending() }
        await waitUntil { firstRun.held == StudioPhotoMaker.concurrency }

        // The next launch, reading what the first left on disk.
        let relaunched = ModelContext(container)
        let given = try relaunched.fetch(FetchDescriptor<CaptureDraft>()).compactMap(\.attempt?.id)
        let nextRun = FakeStudio()
        await CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: nextRun,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: relaunched
        ).resumePending()

        #expect(given.count == 4)
        #expect(Set(nextRun.requests.compactMap(\.attempt)) == Set(given))
        #expect(Set(firstRun.requests.compactMap(\.attempt)).isSubset(of: Set(given)))
        let states = try relaunched.fetch(FetchDescriptor<CaptureDraft>()).map(\.studioState)
        #expect(states.allSatisfy { $0 == .done })
        firstRun.releaseAll()
        await resuming.value
    }

    @Test func launchingTwiceSendsOnce() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let capture = model(studio: studio)

        async let first: Void = capture.resumePending()
        async let second: Void = capture.resumePending()
        _ = await (first, second)

        #expect(studio.requests.count == 1)
        #expect(draft.studioState == .done)
    }

    /// Added to the closet while it's being sent again: the piece keeps the mark until the drawing lands.
    @Test func theMarkTravelsToTheClosetPiece() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let resuming = Task { await capture.resumePending() }
        await waitUntil { studio.held == 1 }
        #expect(draft.studioResent == true)

        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        #expect(record.studioResent == true)
        studio.releaseAll()
        await resuming.value

        #expect(record.studioState == .done)
        #expect(record.studioResent == nil)
    }

    @Test func undoOfAShopPhotoBringsTheMarkBack() async throws {
        let record = try pendingRecord()
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let resuming = Task { await capture.resumePending() }
        await waitUntil { studio.held == 2 }

        let shop = try #require(URL(string: "https://shop.test/p.jpg"))
        let recordChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: record)
        let draftChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: draft)
        #expect(record.studioResent == nil && draft.studioResent == nil, "the shop's photo isn't drawn")
        capture.restore(record, to: recordChange.previous)
        capture.restore(draft, to: draftChange.previous)

        #expect(record.studioState == .pending && record.studioResent == true)
        #expect(draft.studioState == .pending && draft.studioResent == true)
        studio.releaseAll()
        await resuming.value
        #expect(record.studioState == .done && draft.studioState == .done)
    }
}

/// The app hosting these tests opens the Simulator's own store, where photos may be waiting with studio photos
/// allowed: it must not send them at launch (`FitMeApp` skips `resumePending()` then).
@Test func theAppKnowsWhenItHostsTests() {
    #expect(AppEnvironment.isHostingTests)
}

/// A renderer that calls `peek` before it draws.
private struct PeekingStudio: StudioRendering {
    let inner: FakeStudio
    let peek: @Sendable () async -> Void

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        await peek()
        return try await inner.render(request)
    }
}
