import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// Pieces whose studio photo was kept before its colors counted: measured once, at launch.
extension StudioColorTests {
    /// A closet piece with a kept studio photo and the phone's colors, as a build before this one left it.
    func keptBefore(category: ItemCategory = .outerwear, metal: MetalTone? = nil) throws -> ItemRecord {
        let record = try record(category: category, metal: metal)
        record.acceptStudio(Self.piece(Self.brown))
        try container.mainContext.save()
        return record
    }

    @Test func aLaunchGivesAPieceKeptBeforeItsStudioColors() async throws {
        let record = try keptBefore()
        let filter = ClosetFilter(colors: [.brown])
        #expect(!filter.matches(record.item, brand: nil))

        await capture().repairColorsFromStudioPhotos()

        let stored = try onDisk(record.itemID)
        #expect(Self.families(stored.colors) == [.brown])
        #expect(stored.phoneColors == Self.phoneBlue.map(StoredColor.init))
        #expect(filter.matches(stored.item, brand: nil))
    }

    @Test func aLaunchCoversADraft() async throws {
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.status = .ready
        draft.colors = Self.phoneBlue.map(StoredColor.init)
        draft.startStudio(phoneCutout: Data("cutout".utf8), source: Self.source)
        draft.acceptStudio(Self.piece(Self.brown))
        container.mainContext.insert(draft)
        try container.mainContext.save()

        await capture().repairColorsFromStudioPhotos()

        let stored = try #require(try ModelContext(container).fetch(FetchDescriptor<CaptureDraft>()).first)
        #expect(Self.families(stored.colors) == [.brown])
        #expect(stored.phoneColors == Self.phoneBlue.map(StoredColor.init))
    }

    @Test func aLaunchSkipsWhatItShouldnt() async throws {
        let measured = try keptBefore()
        measured.phoneColors = [StoredColor(ItemColor(hex: "#000000"))]
        let shop = try keptBefore()
        shop.productURL = URL(string: "https://shop.test/p")
        let watch = try keptBefore(category: .watch, metal: .gold)
        let phoneOnly = try record()
        try container.mainContext.save()

        await capture().repairColorsFromStudioPhotos()

        for piece in [measured, shop, watch, phoneOnly] {
            let stored = try onDisk(piece.itemID)
            #expect(stored.colors == Self.phoneBlue.map(StoredColor.init))
            #expect(stored.phoneColors == piece.phoneColors)
        }
    }

    /// Each write of a piece's colors starts work wherever colors are watched (Today's outfits): all are written
    /// together, after every piece is measured.
    @Test func everyPieceIsMeasuredBeforeAnyIsWritten() async throws {
        let first = try keptBefore()
        _ = try keptBefore()
        let measured = OSAllocatedUnfairLock(initialState: 0)
        let writtenEarly = OSAllocatedUnfairLock(initialState: false)
        let colors = Self.phoneBlue.map(StoredColor.init)
        let container = container
        let id = first.itemID
        let capture = capture(whileMeasuring: {
            guard measured.withLock({ count in
                count += 1
                return count
            }) == 2 else { return }
            let early = await MainActor.run {
                let found = try? container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first { $0.itemID == id }
                return found?.colors != colors
            }
            writtenEarly.withLock { $0 = early }
        })

        await capture.repairColorsFromStudioPhotos()

        #expect(measured.withLock { $0 } == 2)
        #expect(!writtenEarly.withLock { $0 })
        #expect(Self.families(first.colors) == [.brown])
    }

    /// Added to the closet while it was measured: the draft is gone, and its closet piece takes the colors.
    @Test func aDraftAddedToTheClosetWhileMeasuredGivesItsPieceTheColors() async throws {
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.status = .ready
        draft.colors = Self.phoneBlue.map(StoredColor.init)
        draft.startStudio(phoneCutout: Data("cutout".utf8), source: Self.source)
        draft.acceptStudio(Self.piece(Self.brown))
        container.mainContext.insert(draft)
        try container.mainContext.save()
        let confirming = OSAllocatedUnfairLock<CaptureModel?>(initialState: nil)
        let container = container
        let capture = capture(whileMeasuring: {
            await MainActor.run {
                let capture = confirming.withLock { $0 }
                let found = try? container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first
                if let capture, let found {
                    capture.confirm(found, as: found.proposedItem)
                }
            }
        })
        confirming.withLock { $0 = capture }

        await capture.repairColorsFromStudioPhotos()

        let stored = try #require(try ModelContext(container).fetch(FetchDescriptor<ItemRecord>()).first)
        #expect(Self.families(stored.colors) == [.brown])
        #expect(stored.phoneColors == Self.phoneBlue.map(StoredColor.init))
    }

    @Test func aSecondLaunchChangesNothingMore() async throws {
        let record = try keptBefore()
        await capture().repairColorsFromStudioPhotos()
        let first = try onDisk(record.itemID)
        let colors = (first.colors, first.phoneColors)

        await capture().repairColorsFromStudioPhotos()

        let second = try onDisk(record.itemID)
        #expect(second.colors == colors.0 && second.phoneColors == colors.1)
    }

    @Test func aPieceWhoseStudioPhotoChangedWhileMeasuringIsntWritten() async throws {
        let record = try keptBefore()
        let green = Self.piece(Self.green)
        let container = container
        let id = record.itemID
        let capture = capture(whileMeasuring: {
            await MainActor.run {
                let found = try? container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first { $0.itemID == id }
                found?.acceptStudio(green)
            }
        })

        await capture.repairColorsFromStudioPhotos()

        #expect(record.colors == Self.phoneBlue.map(StoredColor.init))
        #expect(record.phoneColors == nil)
    }
}
