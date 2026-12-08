import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// During the trip: what reviews of the first version found (pieces gone from the bag, days the bag can't dress,
/// the outfit count, saves that fail, what's bought and what's pending).
@MainActor
struct TripUnderwayEdgeTests: TripUnderwayTesting {
    let closet = try! DemoCloset.items()
    let container = try! Persistence.makeInMemoryContainer()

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
            await model.askForReview(closet: closet, unit: .celsius)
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

    // MARK: Codex review of 9c61108

    /// The stylist swaps a planned shirt for a new one mid-trip: the new shirt waits under "New in your bag" like
    /// any added piece, and the day that wore the old one is dressed without it.
    @Test func aShirtTheStylistBringsWaitsForADayLikeAnyAddedPiece() async throws {
        let model = await model()
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let last = try #require(model.details.outfits.indices.last)
        let planned = try #require(model.details.outfits[last].itemIDs.compactMap { byID[$0] }.first {
            $0.category == .top
        })
        let shirt = try unpacked(model)

        await model.apply(
            CapsuleReview.Change(leaveOut: planned.id, bring: shirt.id, why: "Fresher."),
            closet: closet,
            now: onDayTwo
        )

        #expect(model.details.outfits.allSatisfy { !$0.itemIDs.contains(shirt.id) })
        #expect(model.details.pendingWearSoon == [shirt.id])
        #expect(!model.details.outfits[last].itemIDs.contains(planned.id))
    }

    /// Days colder than anything in the closet (here, one with no coats or layers) are planned in the warmest the
    /// bag has. Taking the top out of one dresses it in the warmest that's left, another top he has with him, and
    /// keeps it marked too cold, as packing does, rather than bare.
    @Test func aDayColderThanTheClosetStaysInTheWarmestTheBagHas() async throws {
        var freezing = TripFixtures.trip()
        for index in freezing.days.indices {
            freezing.days[index].weather = DailyWeather(
                feelsLikeMinC: -12,
                feelsLikeMaxC: -8,
                precipitationChance: 0,
                source: .manual
            )
        }
        let closet = closet.filter { ![.outerwear, .midLayer].contains($0.category) }
        let model = await model(trip: freezing, packingFrom: closet)
        let last = try #require(model.details.outfits.indices.last)
        try #require(model.details.outfits[last].isTooCold)
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let top = try #require(model.details.outfits[last].itemIDs.compactMap { byID[$0] }.first {
            $0.category == .top
        })

        // A second top, in the bag and out of "New in your bag", so the bag can still dress the day without the first.
        let sweater = try #require(closet.first { $0.category == .top && $0.warmth >= 3 && $0.id != top.id })
        await model.bring([sweater], closet: closet, now: onDayTwo)
        model.notNow(sweater.id)

        await model.leaveOut(top, closet: closet, now: onDayTwo)

        #expect(model.details.outfits[last].isCovered, "dressed in the warmest that's left")
        #expect(!model.details.outfits[last].itemIDs.contains(top.id))
        #expect(model.details.outfits[last].isTooCold)
    }

    /// Bought on the trip stays bought: taken out and put back, it's still in the Bought section, and coming home
    /// unworn doesn't count against packing it.
    @Test func aBoughtPieceTakenOutAndBackIsStillBought() async throws {
        let model = await model()
        let shirt = try unpacked(model)
        model.addBought(shirt.id, now: onDayTwo)

        await model.leaveOut(shirt, closet: closet, now: onDayTwo)
        #expect(!model.details.packedItemIDs.contains(shirt.id))
        await model.bring([shirt], closet: closet, now: onDayTwo)

        #expect(model.details.boughtOnTrip.contains(shirt.id))
        var home = model.details
        home.debrief = TripDebrief(wornItemIDs: [], completedAt: onDayThree)
        #expect(!home.packedUnwornItemIDs.contains(shirt.id))
    }

    /// Wear it soon and Not now that couldn't be saved leave the trip as it was, and say nothing worked.
    @Test func wearItSoonAndNotNowThatCantBeSavedChangeNothing() async throws {
        let fails = Box(false)
        let model = await model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        let shirt = try unpacked(model)
        await model.bring([shirt], closet: closet, now: onDayTwo)
        let packed = try #require(closet.first { $0.id == model.details.packedItemIDs[0] })
        let before = model.details
        model.toast = nil
        fails.value = true

        model.wearSoon(packed)
        #expect(model.details == before)
        #expect(model.record.details == before)
        #expect(model.toast == nil)

        model.notNow(shirt.id)
        #expect(model.details.wearSoon == [shirt.id])
        #expect(model.record.details == before)
    }

    /// A shirt already planned on a day is put under "New in your bag". Taking that day's tote out finishes the day
    /// again, keeping its clothes: the shirt was already chosen for it.
    @Test func aPendingPieceAlreadyPlannedOnADayStaysInItWhenAnExtraGoes() async throws {
        let model = await model()
        let byID = Dictionary(uniqueKeysWithValues: closet.map { ($0.id, $0) })
        let last = try #require(model.details.outfits.indices.last)
        let pieces = model.details.outfits[last].itemIDs.compactMap { byID[$0] }
        let clothes = pieces.filter(\.category.isCore).map(\.id)
        let top = try #require(pieces.first { $0.category == .top })
        let extra = try #require(pieces.first { $0.category.isExtra })
        model.wearSoon(top)

        await model.leaveOut(extra, closet: closet, now: onDayTwo)

        let kept = model.details.outfits[last].itemIDs.filter { byID[$0]?.category.isCore == true }
        #expect(Set(kept) == Set(clothes))
        #expect(!model.details.outfits[last].itemIDs.contains(extra.id))
    }
}
