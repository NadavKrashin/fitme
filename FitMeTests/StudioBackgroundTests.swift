import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// A drawing in flight keeps the app running when the owner leaves it, and nothing new is sent while the app is in the
/// background: the proxy counts a drawing as soon as it takes it, so one cut off by iOS costs a photo never received.
@MainActor
struct StudioBackgroundTests {
    let container = try! Persistence.makeInMemoryContainer()

    private let phone = Data("cutout".utf8)
    private let source = Data("source".utf8)
    private let consent = ConsentBox(.allowed, studio: .allowed)
    private let activity = FakeAppActivity()

    private func pendingDraft() throws -> CaptureDraft {
        let draft = CaptureDraft(originalImage: Data([1]))
        container.mainContext.insert(draft)
        draft.startStudio(phoneCutout: phone, source: source)
        try container.mainContext.save()
        return draft
    }

    private func maker(
        _ renderer: any StudioRendering,
        lookUp: ((String) throws -> (any StudioPhotoHolding)?)? = nil
    ) -> StudioPhotoMaker {
        StudioPhotoMaker(
            renderer: renderer,
            consent: consent,
            processor: FakePhotoProcessor(),
            activity: activity,
            context: container.mainContext,
            lookUp: lookUp
        )
    }

    /// Background time is held while the renderer works, and given back once the result is on the piece and saved.
    @Test func timeIsHeldFromBeforeTheSendUntilTheDrawingHasLanded() async throws {
        let draft = try pendingDraft()
        let activity = activity
        let heldWhileDrawing = OSAllocatedUnfairLock(initialState: [Int]())
        let studio = WatchedStudio(inner: FakeStudio()) {
            let holding = await MainActor.run { activity.holding }
            heldWhileDrawing.withLock { $0.append(holding) }
        }
        var landedWhenGivenBack: StudioState?
        activity.onEnd = { landedWhenGivenBack = draft.studioState }
        let maker = maker(studio)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(heldWhileDrawing.withLock { $0 } == [1])
        #expect(activity.ended == [1])
        #expect(landedWhenGivenBack == .done)
        #expect(!draft.hasChanges, "saved before the time was given back")
    }

    @Test func timeIsGivenBackOnceWhenTheDrawingFails() async throws {
        let draft = try pendingDraft()
        let maker = maker(FakeStudio(error: .api(status: 502, type: "api_error", message: nil)))
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(draft.studioState == .failed)
        #expect(activity.asked == 1)
        #expect(activity.ended == [1])
    }

    @Test func timeIsGivenBackOnceWhenTheJobIsDroppedBeforeItsSent() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
        container.mainContext.delete(draft)
        try container.mainContext.save()

        await maker.draw([job])

        #expect(studio.requests.isEmpty)
        #expect(activity.ended.count == activity.asked, "each given back once")
        #expect(activity.holding == 0)
    }

    /// The piece is found before the send, and can't be looked up when the drawing comes back.
    @Test func timeIsGivenBackOnceWhenThePieceCantBeLookedUpToLand() async throws {
        let draft = try pendingDraft()
        let lookUps = OSAllocatedUnfairLock(initialState: 0)
        let maker = maker(FakeStudio()) { _ in
            let count = lookUps.withLock { count in
                count += 1
                return count
            }
            guard count == 1 else { throw LookupFailed() }
            return draft
        }
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(draft.studioState == .pending, "left for the next launch")
        #expect(activity.ended == [1])
        #expect(activity.holding == 0)
    }

    /// iOS takes the time back mid-drawing: given back then, and not a second time when the drawing lands.
    @Test func timeThatRunsOutIsGivenBackOnce() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        studio.hold()
        let maker = maker(studio)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
        let drawing = Task { await maker.draw([job]) }
        await waitUntil { studio.held == 1 }

        activity.expire()
        #expect(activity.ended == [1])
        studio.releaseAll()
        await drawing.value

        #expect(activity.ended == [1])
        #expect(draft.studioState == .done)
    }

    @Test func timeIOSRefusesStillDraws() async throws {
        let draft = try pendingDraft()
        activity.deniesBackgroundTime = true
        let maker = maker(FakeStudio())
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(draft.studioState == .done)
        #expect(activity.ended.isEmpty)
    }

    @Test func nothingIsSentWhileTheAppIsInTheBackground() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
        activity.isInBackground = true

        let drawing = Task { await maker.draw([job]) }
        await waitUntil { activity.waitingCount == 1 }
        #expect(studio.requests.isEmpty)
        #expect(activity.asked == 0, "no background time asked for a drawing that hasn't started")

        activity.isInBackground = false
        await drawing.value
        #expect(studio.requests.count == 1)
        #expect(draft.studioState == .done)
    }

    /// Called off while it waits for the app to come back (the launch's work cancelled): nothing is sent, and it
    /// isn't a failed drawing, so the piece stays pending for the next launch.
    @Test func aDrawingCancelledWhileWaitingForTheForegroundIsntSent() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let maker = maker(studio)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
        activity.isInBackground = true

        let drawing = Task { await maker.draw([job]) }
        await waitUntil { activity.waitingCount == 1 }
        drawing.cancel()
        await drawing.value

        #expect(studio.requests.isEmpty)
        #expect(draft.studioState == .pending)
        #expect(draft.studioFailure == nil)
        #expect(activity.waitingCount == 0)
        #expect(activity.holding == 0)
    }

    /// The same, when it's the proxy's own wait before the send that is called off.
    @Test func aDrawingCancelledWhileTheProxyWaitsIsntSent() async throws {
        let draft = try pendingDraft()
        let transport = RecordingTransport(body: "")
        let proxy = try ProxyStudio(
            endpoint: #require(URL(string: "https://proxy.test/v1/studio")),
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: consent,
            untilForeground: { withUnsafeCurrentTask { $0?.cancel() } }
        )
        let maker = maker(proxy)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(await transport.requests.isEmpty)
        #expect(draft.studioState == .pending)
        #expect(draft.studioFailure == nil)
        #expect(activity.holding == 0)
        #expect(activity.ended == [1])
    }
}

private struct LookupFailed: Error {}

/// A renderer that calls `watch` before it draws.
private struct WatchedStudio: StudioRendering {
    let inner: FakeStudio
    let watch: @Sendable () async -> Void

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        await watch()
        return try await inner.render(request)
    }
}
