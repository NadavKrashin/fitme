import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// A try's attempt goes with the piece: to the closet piece the draft becomes, and back with Undo.
extension StudioPhotoFlowTests {
    private func onDiskRecord() throws -> ItemRecord {
        try #require(try ModelContext(container).fetch(FetchDescriptor<ItemRecord>()).first)
    }

    @Test func theAttemptGoesToTheClosetPieceWhileTheReplyIsAwaited() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        let attempt = try #require(draft.studioAttempt)

        capture.confirm(draft, as: draft.proposedItem)

        #expect(try onDiskRecord().studioAttempt == attempt)
        studio.releaseAll()
        await importing.value
        let record = try #require(try records().first)
        #expect(record.studioState == .done)
        #expect(studio.receipts == studio.requests.compactMap(\.attempt))
    }

    @Test func theAttemptGoesToTheClosetPieceWhileTheRequestIsSigned() async throws {
        let studio = FakeStudio()
        let signed = AsyncGate()
        let signing = StillWantedStudio(inner: WatchingStudio(inner: studio) { _ in await signed.wait() })
        let capture = CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: signing,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: container.mainContext
        )
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { signed.waiting == 1 }
        let draft = try #require(try drafts().first)
        let attempt = try #require(draft.attempt)

        capture.confirm(draft, as: draft.proposedItem)
        #expect(try onDiskRecord().attempt == attempt, "the first ask's inputs too")
        signed.open()
        await importing.value

        #expect(studio.requests.map(\.attempt) == [attempt.id])
        #expect(try #require(try records().first).studioState == .done)
    }

    @Test func theAttemptComesBackThroughBothUndoPaths() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1]), Data([2])])) }
        await waitUntil { studio.held == 2 }
        let pieces = try drafts()
        capture.confirm(pieces[0], as: pieces[0].proposedItem)
        let record = try #require(try records().first)
        let draft = pieces[1]
        let attempts = (record.studioAttempt, draft.studioAttempt)
        #expect(attempts.0 != nil && attempts.1 != nil)

        let shop = try #require(URL(string: "https://shop.test/p.jpg"))
        let recordChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: record)
        let draftChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: draft)
        #expect(record.studioAttempt == nil && draft.studioAttempt == nil, "the shop's photo isn't drawn")
        capture.restore(record, to: recordChange.previous)
        capture.restore(draft, to: draftChange.previous)

        #expect(record.studioAttempt == attempts.0 && record.studioState == .pending)
        #expect(draft.studioAttempt == attempts.1 && draft.studioState == .pending)
        studio.releaseAll()
        await importing.value
        #expect(record.studioState == .done && draft.studioState == .done)
    }
}
