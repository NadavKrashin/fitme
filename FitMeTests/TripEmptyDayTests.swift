import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// During the trip nothing replans, so a day left bare by a piece taken out stays bare until it's dressed by hand from
/// the bag. And edits, including their Undo, are saved or left as they were, never shown half done.
@MainActor
struct TripEmptyDayTests: TripUnderwayTesting {
    let closet = try! DemoCloset.items()
    let container = try! Persistence.makeInMemoryContainer()

    /// Nadav's example: the only shoes taken out on day 2, new ones bought. The bag can dress the bare days again.
    private func bareDaysWithNewShoes(_ model: TripModel) async throws -> (shoes: Item, bare: [Int]) {
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let packedShoes = model.details.packedItemIDs.compactMap { byID[$0] }.filter { $0.category == .shoes }
        for pair in packedShoes {
            await model.leaveOut(pair, closet: closet, now: onDayTwo)
        }
        let bought = try unpacked(model, .shoes)
        model.addBought(bought.id, now: onDayTwo)
        let bare = model.details.outfits.indices.filter { !model.details.outfits[$0].isCovered }
        try #require(bare.count > 1)
        return (bought, bare)
    }

    @Test func aBareDayDuringTheTripCanBeDressedFromTheBag() async throws {
        let model = await model()
        let (shoes, bare) = try await bareDaysWithNewShoes(model)
        model.refreshOffers(closet: closet, now: onDayTwo)
        #expect(model.offers[shoes.id] != nil)
        let slot = try #require(bare.last)
        let choice = try #require(model.alternatives(to: slot, closet: closet).first)
        try #require(choice.outfit.items.contains { $0.id == shoes.id }, "the bag's only shoes")

        model.swap(slot, to: choice.outfit, closet: closet)

        #expect(Set(model.details.outfits[slot].itemIDs) == Set(choice.outfit.allItems.map(\.id)))
        #expect(model.details.outfits[slot].isCovered)
        #expect(!model.details.outfits[slot].needsUnpackedPieces)
        #expect(!model.details.wearSoon.contains(shoes.id), "off New in your bag: it's worn now")
        #expect(model.offers[shoes.id] == nil)
        #expect(model.record.details == model.details)
        #expect(model.toast?.message == "Outfit swapped")
    }

    @Test func aChoiceThatCantBeSavedChangesNothing() async throws {
        let fails = Box(false)
        let model = await model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        let (shoes, bare) = try await bareDaysWithNewShoes(model)
        model.refreshOffers(closet: closet, now: onDayTwo)
        let slot = try #require(bare.last)
        let choice = try #require(model.alternatives(to: slot, closet: closet).first)
        let before = model.details
        let offer = model.offers[shoes.id]
        fails.value = true

        model.swap(slot, to: choice.outfit, closet: closet)

        #expect(model.details == before)
        #expect(model.record.details == before)
        #expect(model.offers[shoes.id] == offer)
        #expect(model.toast?.message == "Couldn't save that")
        #expect(model.toast?.undo == nil)
    }

    // MARK: Undo

    @Test func anUndoDuringTheTripThatCantBeSavedChangesNothing() async throws {
        let fails = Box(false)
        let model = await model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)
        let undo = try #require(model.toast?.undo)
        let packed = model.details
        fails.value = true

        undo()

        #expect(model.details == packed)
        #expect(model.record.details == packed)
        #expect(model.toast?.message == "Couldn't undo that")
        #expect(model.toast?.undo == nil)
    }

    @Test func anUndoBeforeTheTripThatCantBeSavedChangesNothing() async throws {
        let fails = Box(false)
        let model = await model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        let packed = try #require(closet.first { model.details.packedItemIDs.contains($0.id) })
        await model.leaveOut(packed, closet: closet, now: TripFixtures.now)
        let undo = try #require(model.toast?.undo)
        let replanned = model.details
        fails.value = true

        undo()

        #expect(model.details == replanned)
        #expect(model.record.details == replanned)
        #expect(model.toast?.message == "Couldn't undo that")
    }

    /// Before the trip, a change to the bag that couldn't be saved leaves the trip as it was and says so. There's
    /// nothing saved to take back, so no Undo.
    @Test func aBagChangeThatCantBeSavedLeavesTheTripAsItWas() async throws {
        let model = await model(save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let before = model.details
        let packed = try #require(closet.first { before.packedItemIDs.contains($0.id) })
        let atHome = try #require(closet.first { !before.packedItemIDs.contains($0.id) })

        await model.leaveOut(packed, closet: closet, now: TripFixtures.now)

        #expect(model.details == before)
        #expect(model.record.details == before)
        #expect(model.toast?.message == "Couldn't save that")
        #expect(model.toast?.undo == nil)

        model.toast = nil
        await model.bring([atHome], closet: closet, now: TripFixtures.now)

        #expect(model.details == before)
        #expect(model.record.details == before)
        #expect(model.toast?.message == "Couldn't save that")
        #expect(model.toast?.undo == nil)
    }
}

/// "New in your bag" is worked out again when a piece in the bag is edited: `Item ==` is identity, so a key holding
/// the pieces must compare their tags.
@MainActor
struct OfferInputsTests {
    let closet = try! DemoCloset.items()

    @Test func anEditToAPieceInTheBagChangesTheKey() async throws {
        let details = await TripPlanner().pack(TripFixtures.trip(), closet: closet, profile: StyleProfile())
        let packed = try #require(closet.firstIndex { details.packedItemIDs.contains($0.id) })
        let atHome = try #require(closet.firstIndex { !details.packedItemIDs.contains($0.id) })
        let before = OfferInputs(details: details, closet: closet)

        var warmer = closet
        warmer[packed].warmth += 1
        #expect(OfferInputs(details: details, closet: warmer) != before)

        var worn = closet
        worn[packed].wearCount += 1
        #expect(OfferInputs(details: details, closet: worn) == before, "wearing it isn't an edit")

        var renamedAtHome = closet
        renamedAtHome[atHome].name += " (old)"
        #expect(OfferInputs(details: details, closet: renamedAtHome) == before, "not in the bag")
        #expect(OfferInputs(details: details, closet: closet.reversed()) == before, "the closet's order doesn't matter")
    }
}
