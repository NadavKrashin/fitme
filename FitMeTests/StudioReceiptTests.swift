import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// The phone tells the proxy it has dealt with a reply, so the proxy throws the drawing away instead of holding it;
/// and a try's job is told apart from another try of the same photo.
@MainActor
struct StudioReceiptTests {
    let container = try! Persistence.makeInMemoryContainer()
    private let source = Data("source".utf8)
    private let consent = ConsentBox(.allowed, studio: .allowed)

    private func pendingDraft() throws -> CaptureDraft {
        let draft = CaptureDraft(originalImage: Data([1]))
        container.mainContext.insert(draft)
        draft.status = .ready
        draft.startStudio(phoneCutout: Data("cutout".utf8), source: source)
        try container.mainContext.save()
        return draft
    }

    private func maker(
        _ renderer: any StudioRendering,
        processor: FakePhotoProcessor = FakePhotoProcessor(),
        save: @escaping (ModelContext) throws -> Void = { try $0.save() },
        lookUp: ((String) throws -> (any StudioPhotoHolding)?)? = nil
    ) -> StudioPhotoMaker {
        StudioPhotoMaker(
            renderer: renderer,
            consent: consent,
            processor: processor,
            activity: FakeAppActivity(),
            context: container.mainContext,
            saveStudio: save,
            pause: { _ in },
            lookUp: lookUp
        )
    }

    private func job(_ maker: StudioPhotoMaker, _ draft: CaptureDraft) throws -> StudioPhotoMaker.Job {
        try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
    }

    // MARK: - The receipt

    @Test func isSentAfterAStudioPhotoLands() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio)

        try await maker.draw([job(maker, draft)])

        #expect(draft.studioState == .done)
        #expect(studio.receipts == studio.requests.compactMap(\.attempt))
        #expect(studio.receipts.count == 1)
    }

    @Test func isSentAfterARejectedDrawing() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio(verdict: .different(["color"]))
        let maker = maker(studio)

        try await maker.draw([job(maker, draft)])

        #expect(draft.studioFailureKind == .mismatch)
        #expect(studio.receipts.count == 1)
    }

    @Test func isSentAfterADrawingThatCantBeCutOut() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio, processor: FakePhotoProcessor(rejectsStudio: true))

        try await maker.draw([job(maker, draft)])

        #expect(draft.studioFailureKind == .unusable)
        #expect(studio.receipts.count == 1)
    }

    /// A 2xx the phone can't read is still the proxy's answer: told, or the proxy would hold what can't be used.
    @Test func isSentAfterAnUnreadableReplyThroughTheProxy() async throws {
        let draft = try pendingDraft()
        let transport = ScriptedTransport([
            "/v1/studio": [(200, "not a studio photo")],
            "/v1/studio/received": [(200, "{}")],
        ])
        let proxy = try ProxyStudio(
            endpoint: #require(URL(string: "https://proxy.test/v1/studio")),
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: consent
        )
        let maker = maker(proxy)
        let job = try job(maker, draft)

        await maker.draw([job])

        #expect(draft.studioState == .failed)
        #expect(await transport.paths == ["/v1/studio", "/v1/studio/received"])
        let receipt = try #require(await transport.requests.last)
        #expect(receipt.httpBody == Data(#"{"attempt":"\#(job.request.attempt ?? "")"}"#.utf8))
    }

    @Test func isSentAfterAReplyDroppedBecauseThePieceIsGone() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let maker = maker(studio)
        let job = try job(maker, draft)
        let drawing = Task { await maker.draw([job]) }
        await waitUntil { studio.held == 1 }

        container.mainContext.delete(draft)
        studio.releaseAll()
        await drawing.value

        #expect(studio.receipts.count == 1)
    }

    /// Codex review: the proxy throws a confirmed drawing away, so a drop is confirmed only once it's on disk. A
    /// delete that never reaches disk leaves the piece pending with this attempt, and the next launch asks for it.
    @Test func isntSentWhenTheDropCouldntBeSaved() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let saves = OSAllocatedUnfairLock(initialState: 0)
        // The save before the send works; the one after the drawing is dropped doesn't.
        let maker = maker(studio, save: { context in
            let count = saves.withLock { count in
                count += 1
                return count
            }
            guard count == 1 else { throw SaveFailed() }
            try context.save()
        })
        let job = try job(maker, draft)
        let drawing = Task { await maker.draw([job]) }
        await waitUntil { studio.held == 1 }

        container.mainContext.delete(draft)
        studio.releaseAll()
        await drawing.value

        #expect(saves.withLock { $0 } == 2, "the drop was saved, and that failed")
        #expect(studio.receipts.isEmpty)
    }

    @Test func isntSentWhenTheResultCouldntBeSaved() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let saves = OSAllocatedUnfairLock(initialState: 0)
        // The save before the send works; the one after the drawing lands doesn't.
        let maker = maker(studio, save: { context in
            let count = saves.withLock { count in
                count += 1
                return count
            }
            guard count == 1 else { throw SaveFailed() }
            try context.save()
        })

        try await maker.draw([job(maker, draft)])

        #expect(studio.requests.count == 1)
        #expect(studio.receipts.isEmpty)
    }

    @Test func isntSentWhenThePieceCouldntBeLookedUp() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        // The store can be read until the drawing is on its way, not when it comes back.
        let broken = OSAllocatedUnfairLock(initialState: false)
        let drawing = WatchingStudio(inner: studio) { _ in broken.withLock { $0 = true } }
        let maker = maker(drawing, lookUp: { _ in
            guard !broken.withLock({ $0 }) else { throw LookupBroke() }
            return draft
        })

        try await maker.draw([job(maker, draft)])

        #expect(studio.requests.count == 1)
        #expect(studio.receipts.isEmpty)
        #expect(draft.studioState == .pending)
    }

    @Test func aReceiptThatFailsChangesNothing() async throws {
        let draft = try pendingDraft()
        let image = Data("drawn".utf8).base64EncodedString()
        let transport = ScriptedTransport([
            "/v1/studio": [(200, #"{"image":"\#(image)","verdict":{"same":true,"problems":[]}}"#)],
            "/v1/studio/received": [(500, #"{"type":"error","error":{"type":"api_error"}}"#)],
        ])
        let proxy = try ProxyStudio(
            endpoint: #require(URL(string: "https://proxy.test/v1/studio")),
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: consent
        )
        let maker = maker(proxy)

        try await maker.draw([job(maker, draft)])

        #expect(draft.studioState == .done)
        #expect(await transport.paths == ["/v1/studio", "/v1/studio/received"])
    }

    // MARK: - Tries of the same photo

    /// An older try still queued when a newer one of the same photo starts: it sends nothing, and leaves the newer
    /// one's place (Undo of a shop photo still finds it).
    @Test func anOlderTryStillQueuedSendsNothing() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio)
        let older = try job(maker, draft)
        draft.failStudio(nil)
        let newer = try job(maker, draft)

        await maker.draw([older])

        #expect(studio.requests.isEmpty)
        maker.settleRestored(draft, id: draft.draftID)
        #expect(draft.studioState == .pending, "the newer try is still on its way")
        #expect(draft.attempt?.id == newer.request.attempt)
    }

    @Test func anOlderTryStillSigningSendsNothing() async throws {
        let draft = try pendingDraft()
        let signed = AsyncGate()
        let studio = FakeStudio()
        let signing = WatchingStudio(inner: studio) { _ in await signed.wait() }
        let maker = maker(StillWantedStudio(inner: signing))
        let older = try job(maker, draft)
        let drawing = Task { await maker.draw([older]) }
        await waitUntil { signed.waiting == 1 }

        draft.failStudio(nil)
        let newer = try job(maker, draft)
        signed.open()
        await drawing.value

        #expect(studio.requests.isEmpty)
        maker.settleRestored(draft, id: draft.draftID)
        #expect(draft.studioState == .pending)
        #expect(draft.attempt?.id == newer.request.attempt)
    }

    @Test func anOlderTrysLateDrawingDoesntLandOnTheNewer() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let maker = maker(studio)
        let older = try job(maker, draft)
        let drawing = Task { await maker.draw([older]) }
        await waitUntil { studio.held == 1 }

        draft.failStudio(nil)
        _ = try job(maker, draft)
        studio.releaseAll()
        await drawing.value

        #expect(draft.studioState == .pending)
        #expect(draft.studioCutout == nil)
        #expect(studio.receipts == [older.request.attempt].compactMap(\.self), "dropped, and told")
    }
}

private struct LookupBroke: Error {}

/// Sends only what's still wanted when it goes, as `ProxyStudio` does after signing.
struct StillWantedStudio: StudioRendering {
    let inner: WatchingStudio

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        try await inner.renderIfWanted(request)
    }

    func received(attempt: String) async {
        await inner.received(attempt: attempt)
    }
}

extension WatchingStudio {
    /// Watches (the signing), then draws only if the piece still wants it.
    func renderIfWanted(_ request: StudioRequest) async throws -> StudioDrawing {
        await watch(request)
        guard await request.stillWanted() else { throw StudioPhotoError.notWanted }
        return try await inner.render(request)
    }
}

/// Holds whoever waits on it until the test opens it.
@MainActor
final class AsyncGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    var waiting: Int {
        waiters.count
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
