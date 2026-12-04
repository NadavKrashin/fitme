import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// During the trip, the bag changes and the days don't replan: a new piece waits under "New in your bag" until the
/// owner picks a day for it, and a piece left out changes only the days to come that wore it.
@MainActor
struct TripUnderwayTests {
    let closet = try! DemoCloset.items()
    let container = try! Persistence.makeInMemoryContainer()

    /// Day 2 of the fixture trip (index 1), at noon UTC: the same date in any time zone the tests run in.
    let onDayTwo = TripFixtures.day(2).addingTimeInterval(12 * 3600)
    /// Day 3 (index 2).
    let onDayThree = TripFixtures.day(3).addingTimeInterval(12 * 3600)

    private func model(
        _ edit: (inout TripDetails) -> Void = { _ in },
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) async -> TripModel {
        var details = await TripPlanner().pack(TripFixtures.trip(), closet: closet, profile: StyleProfile())
        edit(&details)
        let record = TripRecord(details: details)
        container.mainContext.insert(record)
        return TripModel(
            record: record,
            planner: TripPlanner(),
            reviewer: FakeCapsuleReviewer(),
            context: container.mainContext,
            save: save
        )
    }

    private func unpacked(_ model: TripModel, _ category: ItemCategory = .top) throws -> Item {
        try #require(closet.first { $0.category == category && !model.details.packedItemIDs.contains($0.id) })
    }

    // MARK: Adding to the bag

    @Test func addingDuringTheTripChangesNoOutfit() async throws {
        let model = await model()
        let before = model.details
        let shirt = try unpacked(model)

        await model.bring([shirt], closet: closet, now: onDayTwo)

        #expect(model.details.outfits == before.outfits)
        #expect(model.details.packedItemIDs == before.packedItemIDs + [shirt.id])
        #expect(model.details.mustPackItemIDs.contains(shirt.id))
        #expect(model.isChecked(shirt.id), "it's with him")
        #expect(model.details.wearSoon == [shirt.id])
        #expect(model.record.details == model.details)
        #expect(model.toast?.message == "Packed \(shirt.name.lowercased())")
    }

    @Test func addingBeforeTheTripStillReplans() async throws {
        let model = await model()
        let shirt = try unpacked(model)

        await model.bring([shirt], closet: closet, now: TripFixtures.now)

        #expect(model.details.packedItemIDs.contains(shirt.id))
        #expect(model.details.wearSoon.isEmpty)
        #expect(!model.isChecked(shirt.id))
    }

    /// Undo takes back that one addition, not one made after it.
    @Test func undoingAnAdditionTakesBackOnlyThatOne() async throws {
        let model = await model()
        let before = model.details
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)
        let undoShirt = try #require(model.toast?.undo)
        let trousers = try unpacked(model, .bottom)
        await model.bring([trousers], closet: closet, now: onDayTwo)

        undoShirt()

        #expect(model.details.packedItemIDs == before.packedItemIDs + [trousers.id])
        #expect(model.details.wearSoon == [trousers.id])
        #expect(!model.isChecked(shirt.id))
        #expect(model.isChecked(trousers.id))
        #expect(!model.details.mustPackItemIDs.contains(shirt.id))
        #expect(model.details.outfits == before.outfits)
    }

    // MARK: New in your bag

    @Test func usingTheOfferChangesThatOneSlot() async throws {
        let model = await model()
        let before = model.details
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)
        model.refreshOffers(closet: closet, now: onDayTwo)
        guard case let .slot(offered)? = model.offers[shirt.id] else {
            Issue.record("expected a day for the shirt")
            return
        }
        #expect(model.details.outfits[offered.slot].dayIndex >= 1, "today or later")

        model.useOffer(for: shirt, closet: closet, now: onDayTwo)

        let changed = model.details.outfits.indices.filter {
            model.details.outfits[$0].itemIDs != before.outfits[$0].itemIDs
        }
        #expect(changed == [offered.slot])
        #expect(model.details.outfits[offered.slot].itemIDs.contains(shirt.id))
        #expect(model.details.wearSoon.isEmpty)
        #expect(model.offers[shirt.id] == nil)

        let undo = try #require(model.toast?.undo)
        undo()
        #expect(model.details.outfits.map(\.itemIDs) == before.outfits.map(\.itemIDs))
        #expect(model.details.wearSoon == [shirt.id], "back under New in your bag")
        #expect(model.details.packedItemIDs.contains(shirt.id), "still in the bag")
    }

    @Test func anotherDayMovesOnToTheNextSlotThatWorks() async throws {
        let model = await model()
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)
        model.refreshOffers(closet: closet, now: onDayTwo)
        guard case let .slot(first)? = model.offers[shirt.id] else {
            Issue.record("expected a day for the shirt")
            return
        }

        model.anotherDay(for: shirt, closet: closet, now: onDayTwo)

        guard case let .slot(next)? = model.offers[shirt.id] else {
            Issue.record("expected another day")
            return
        }
        #expect(next.slot > first.slot)
        model.refreshOffers(closet: closet, now: onDayTwo)
        #expect(model.offers[shirt.id] == .slot(next), "a refresh keeps the day it moved on to")
    }

    @Test func notNowKeepsThePieceAndWearItSoonBringsItBack() async throws {
        let model = await model()
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)

        model.notNow(shirt.id)
        #expect(model.details.wearSoon.isEmpty)
        #expect(model.details.packedItemIDs.contains(shirt.id))

        model.wearSoon(shirt)
        #expect(model.details.wearSoon == [shirt.id])
        #expect(model.toast?.message == "Finding a day for \(shirt.name.lowercased())")
    }

    /// A piece packed from home, which FitMe didn't plan into any day, comes into the rotation.
    @Test func wearItSoonWorksForAPiecePackedFromHome() async throws {
        let model = await model()
        let packed = try #require(closet.first { model.details.packedItemIDs.contains($0.id) })

        model.wearSoon(packed)
        model.wearSoon(packed)

        #expect(model.details.wearSoon == [packed.id])
    }

    @Test func whenTheOfferedSlotComes() {
        let tonight = PlannedOutfit(dayIndex: 3, occasion: .date, itemIDs: [])
        let today = PlannedOutfit(dayIndex: 3, occasion: .casual, itemIDs: [])
        let tomorrow = PlannedOutfit(dayIndex: 4, occasion: .casual, itemIDs: [])
        let later = PlannedOutfit(dayIndex: 6, occasion: .casual, itemIDs: [])

        #expect(TripModel.when(tonight, today: 3) == "tonight")
        #expect(TripModel.when(today, today: 3) == "today")
        #expect(TripModel.when(tomorrow, today: 3) == "tomorrow")
        #expect(TripModel.when(later, today: 3) == "on Day 7")
    }

    // MARK: Leaving out

    /// Shoes are worn on most days. Left out on day 3, only the days from then on that wore them change; the day
    /// worn and the day gone by keep them.
    @Test func leavingOutDuringTheTripChangesOnlyTheDaysToComeThatWoreIt() async throws {
        let model = await model { details in
            details.outfits[0].wornOn = TripFixtures.day(1)
        }
        let before = model.details
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let shoes = try #require(before.packedItemIDs
            .filter { byID[$0]?.category == .shoes }
            .max { a, b in before.plannedDayNumbers(wearing: a).count < before.plannedDayNumbers(wearing: b).count })
        let item = try #require(byID[shoes])
        try #require(before.outfits.contains { $0.dayIndex >= 2 && $0.itemIDs.contains(shoes) })

        await model.leaveOut(item, closet: closet, now: onDayThree)

        #expect(!model.details.packedItemIDs.contains(shoes))
        #expect(model.toast?.message == "\(item.name) is out of the bag")
        for (index, planned) in model.details.outfits.enumerated() {
            let old = before.outfits[index]
            if planned.dayIndex < 2 || !old.itemIDs.contains(shoes) {
                #expect(planned.itemIDs == old.itemIDs, "day \(planned.dayIndex + 1) is left as it was")
            } else {
                #expect(!planned.itemIDs.contains(shoes), "day \(planned.dayIndex + 1) is dressed again")
            }
        }
    }

    // MARK: Swap

    /// A worn outfit is what was worn: swapping it would keep the old wear (and its photo) under new clothes.
    @Test func aWornOutfitCantBeSwapped() async throws {
        let model = await model()
        let itemsByID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        for item in closet {
            container.mainContext.insert(ItemRecord(item: item))
        }
        model.wear(0, itemsByID: itemsByID, on: TripFixtures.day(1))
        let worn = model.details.outfits[0]
        let alternative = try #require(model.alternatives(to: 0, closet: closet).first)

        model.swap(0, to: alternative.outfit, closet: closet)

        #expect(model.details.outfits[0] == worn)
    }

    /// A slot planned in the warmest the bag had keeps no "too cold" mark once it's swapped for an outfit warm enough.
    @Test func aSwapJudgesTheNewOutfitsWarmth() async throws {
        let model = await model { details in
            details.outfits[1].isTooCold = true
            details.outfits[1].needsUnpackedPieces = true
        }
        let alternative = try #require(model.alternatives(to: 1, closet: closet).first)

        model.swap(1, to: alternative.outfit, closet: closet)

        #expect(!model.details.outfits[1].isTooCold)
        #expect(!model.details.outfits[1].needsUnpackedPieces)
    }

    // MARK: Bought on the trip

    @Test func aPieceBoughtOnTheTripJoinsTheBagAsBought() async throws {
        let model = await model()
        let before = model.details
        let shirt = try unpacked(model)

        #expect(model.addBought(shirt.id, now: onDayTwo))

        #expect(model.details.boughtOnTrip == [shirt.id])
        #expect(model.details.packedItemIDs.contains(shirt.id))
        #expect(model.isChecked(shirt.id))
        #expect(model.details.wearSoon == [shirt.id])
        #expect(model.details.outfits == before.outfits)
    }

    /// When the trip can't be saved, nothing changes, and the same piece can be added again.
    @Test func aBoughtPieceThatCantBeSavedCanBeAddedAgain() async throws {
        let fails = Box(true)
        let model = await model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        let before = model.details
        let shirt = try unpacked(model)

        #expect(!model.addBought(shirt.id, now: onDayTwo))
        #expect(model.details == before)
        #expect(model.record.details == before)

        fails.value = false
        #expect(model.addBought(shirt.id, now: onDayTwo))
        #expect(model.details.boughtOnTrip == [shirt.id])
    }

    // MARK: Review fixes

    /// A piece under "New in your bag" that a repack left out is offered nowhere, and the repack drops it.
    @Test func aPendingPieceNoLongerInTheBagIsNotOffered() async throws {
        let gone = try #require(closet.first { $0.category == .top })
        let model = await model { details in
            details.packedItemIDs.removeAll { $0 == gone.id }
            details.wearSoon = [gone.id]
        }

        model.refreshOffers(closet: closet, now: onDayTwo)

        #expect(model.details.pendingWearSoon.isEmpty)
        #expect(model.offers[gone.id] == nil)
        var stale = TripFixtures.trip()
        stale.wearSoon = ["not-in-the-closet"]
        let repacked = await TripPlanner().pack(stale, closet: closet, profile: StyleProfile())
        #expect(repacked.wearSoon.isEmpty)
    }

    /// With every pair of shoes taken out, the days to come can't be dressed from the bag, though the closet at
    /// home could: they say so, as a packed trip does. The bag then makes no outfits.
    @Test func takingOutEveryPairOfShoesLeavesDaysTheClosetCouldDress() async throws {
        let model = await model()
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let shoes = model.details.packedItemIDs.compactMap { byID[$0] }.filter { $0.category == .shoes }
        let countBefore = model.details.outfitCount
        try #require(!shoes.isEmpty && countBefore > 0)

        for pair in shoes {
            await model.leaveOut(pair, closet: closet, now: onDayTwo)
        }

        let toCome = model.details.outfits.filter { $0.dayIndex >= 1 }
        #expect(toCome.allSatisfy { !$0.isCovered && $0.needsUnpackedPieces })
        #expect(model.details.outfitCount == 0)
        #expect(model.details.uncoveredNotes(now: onDayTwo).last?.hasSuffix("Add a piece you have with you.") == true)
    }

    @Test func aPieceThatMakesNewOutfitsRaisesTheCount() async throws {
        let model = await model()
        let before = model.details.outfitCount
        let shirt = try unpacked(model)

        await model.bring([shirt], closet: closet, now: onDayTwo)

        #expect(model.details.outfitCount > before)
        let undo = try #require(model.toast?.undo)
        undo()
        #expect(model.details.outfitCount == before)
    }

    /// The same bag counted again mid-trip gives the number packing gave.
    @Test func theCountMatchesPacking() async {
        let model = await model()

        let recounted = TripPlanner().outfitCount(of: model.details, closet: closet, profile: StyleProfile())

        #expect(recounted == model.details.outfitCount)
    }

    /// A suggestion that couldn't be saved stays, so it can be applied again; during the trip and before it.
    @Test func aSuggestionThatCouldntBeSavedStays() async {
        let fails = Box(true)
        let save = { (context: ModelContext) in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        }
        for now in [onDayTwo, TripFixtures.now] {
            fails.value = true
            let model = await model(save: save)
            await model.askForReview(closet: closet)
            guard case let .reviewed(review) = model.review, let change = review.changes.first else {
                Issue.record("expected a suggestion")
                return
            }

            await model.apply(change, closet: closet, now: now)
            #expect(model.review == .reviewed(review), "kept after a failed save")

            fails.value = false
            await model.apply(change, closet: closet, now: now)
            #expect(model.review == .reviewed(CapsuleReview(verdict: review.verdict, changes: [])))
        }
    }

    /// No laundry, and the packed bag has a top for each day. Taking out the top of a day to come leaves that day
    /// in an outfit that repeats a top, as packing would, not bare (found in the Simulator, 2026-12-04).
    @Test func takingOutADaysOnlyTopRepeatsOneRatherThanLeavingItBare() async throws {
        let model = await model()
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let last = try #require(model.details.outfits.indices.last)
        let top = try #require(model.details.outfits[last].itemIDs.compactMap { byID[$0] }.first {
            $0.category == .top || $0.category == .onePiece
        })

        await model.leaveOut(top, closet: closet, now: onDayTwo)

        let redressed = model.details.outfits[last]
        #expect(redressed.isCovered, "the bag still dresses the day")
        #expect(!redressed.itemIDs.contains(top.id))
        #expect(redressed.repeatsAPiece, "Repeats a top")
        #expect(!model.details.uncoveredNotes(now: onDayTwo).contains { $0.contains("nothing from your bag") })
    }

    @Test func leavingOutBeforeTheTripStillSaysItStaysHome() async throws {
        let model = await model()
        let item = try #require(closet.first { $0.id == model.details.packedItemIDs[0] })

        await model.leaveOut(item, closet: closet, now: TripFixtures.now)

        #expect(model.toast?.message == "\(item.name) stays home")
    }
}
