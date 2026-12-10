import Foundation
import Testing
@testable import FitMe

/// Why a studio photo failed travels with the photo: onto the closet piece, and back with Undo.
extension StudioPhotoFlowTests {
    @Test func aFailedDraftAddedToTheClosetKeepsWhy() async throws {
        let capture = model(studio: FakeStudio(verdict: .different(["pockets"])))
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)
        #expect(draft.studioFailureKind == .mismatch)

        capture.confirm(draft, as: draft.proposedItem)

        let record = try #require(try records().first)
        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .mismatch)
    }

    @Test func aDrawingThatFailsAfterAddToClosetSaysWhyOnThePiece() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)

        studio.fail(with: .api(status: 429, type: "allowance_exceeded", message: nil))
        studio.releaseAll()
        await importing.value

        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .limitMonth)
    }

    @Test func undoBackToAFailedPhotoBringsBackWhy() async throws {
        let capture = model(studio: FakeStudio(error: .api(status: 503, type: "ai_paused", message: nil)))
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        #expect(record.studioFailureKind == .paused)

        let change = try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: shopPage,
            for: record
        )
        #expect(record.studioFailure == nil, "the shop's photo isn't drawn")

        capture.restore(record, to: change.previous)
        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .paused)
    }
}
