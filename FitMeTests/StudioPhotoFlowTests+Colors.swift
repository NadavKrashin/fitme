import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// A kept studio photo's colors go with the piece: to the closet piece the draft becomes, and back with Undo.
extension StudioPhotoFlowTests {
    private var drawsBrown: FakePhotoProcessor {
        FakePhotoProcessor(hasStudioSource: true, studioImage: StudioColorTests.piece(StudioColorTests.brown))
    }

    private static let phoneNavy = [StoredColor(ItemColor(hex: "#1F2A44"))]

    private func storedRecord() throws -> ItemRecord {
        try #require(try ModelContext(container).fetch(FetchDescriptor<ItemRecord>()).first)
    }

    @Test func aDrawingThatLandsOnTheClosetPieceGivesItsColors() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio, processor: drawsBrown)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)

        capture.confirm(draft, as: draft.proposedItem)
        studio.releaseAll()
        await importing.value

        let record = try storedRecord()
        #expect(StudioColorTests.families(record.colors) == [.brown])
        #expect(record.phoneColors == Self.phoneNavy)
    }

    /// The review screen's copy was made before the drawing landed: Add to closet keeps the owner's edits and
    /// takes the draft's colors as they are now.
    @Test func addToClosetAfterTheDrawingLandedTakesItsColors() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio, processor: drawsBrown)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        var reviewed = draft.proposedItem
        reviewed.name = "Biker jacket"

        studio.releaseAll()
        await importing.value
        #expect(draft.studioState == .done)
        capture.confirm(draft, as: reviewed)

        let record = try storedRecord()
        #expect(record.name == "Biker jacket")
        #expect(StudioColorTests.families(record.colors) == [.brown])
        #expect(record.phoneColors == Self.phoneNavy)
    }

    @Test func aShopPhotoReplacesTheStudioColorsAndUndoBringsThemBack() async throws {
        let capture = model(studio: FakeStudio(), processor: drawsBrown)
        await capture.importPhotos(loaders([Data([1]), Data([2])]))
        let pieces = try drafts()
        capture.confirm(pieces[0], as: pieces[0].proposedItem)
        let record = try #require(try records().first)
        let draft = pieces[1]
        let studioColors = (record.colors, draft.colors)
        #expect(StudioColorTests.families(studioColors.0) == [.brown])
        #expect(StudioColorTests.families(studioColors.1) == [.brown])

        let shop = try #require(URL(string: "https://shop.test/p.jpg"))
        let recordChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: record)
        let draftChange = try await capture.useProductPhoto(at: shop, from: shopPage, for: draft)
        #expect(record.phoneColors == nil && draft.phoneColors == nil, "the shop's photo is measured, not drawn")
        #expect(record.colors == Self.phoneNavy && draft.colors == Self.phoneNavy)

        capture.restore(record, to: recordChange.previous)
        capture.restore(draft, to: draftChange.previous)
        #expect(record.colors == studioColors.0 && record.phoneColors == Self.phoneNavy)
        #expect(draft.colors == studioColors.1 && draft.phoneColors == Self.phoneNavy)
    }

    @Test func aDraftProcessedAgainIsMeasuredAgain() async throws {
        let capture = model(studio: FakeStudio(), processor: drawsBrown)
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)
        #expect(draft.phoneColors == Self.phoneNavy)

        draft.startStudio(phoneCutout: Data("new".utf8), source: nil)

        #expect(draft.phoneColors == nil, "a new photo: the colors are its own again")
    }
}
