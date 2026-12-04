import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// "Before you buy": nothing is stored until Bought it, and Check another starts again on the same closet.
@MainActor
struct StoreCheckPurchaseTests: StoreCheckTesting {
    let container = try! Persistence.makeInMemoryContainer()
    let baselines = Counter()
    let considered = Counter()

    // MARK: Bought it

    @Test func boughtItAddsThePieceAsReadAndEdited() async throws {
        let check = model(tagger: FakeTagger(itemBox: ItemBox(x0: 100, y0: 100, x1: 900, y1: 900)))
        await check.check(load(photo), closet: closet)
        var edited = try #require(check.piece)
        edited.name = "Navy merino crewneck"
        await check.edit(edited, closet: closet)

        check.buy()

        #expect(check.purchase == .added)
        let record = try #require(try records().first)
        #expect(try records().count == 1)
        #expect(record.name == "Navy merino crewneck")
        #expect(record.photo == Data("photo".utf8) + photo)
        #expect(record.cutout?.starts(with: Data("cropped".utf8)) == true, "the cropped cutout")
        #expect(record.item.colors.map(\.hex) == ["#1F2A44"])
        #expect(record.sourceFingerprint == CaptureModel.fingerprint(of: photo))
        #expect(record.item.hasSameTags(as: edited))
    }

    @Test func boughtItGivesBackTheNewPiecesID() async throws {
        let check = model()
        await check.check(load(photo), closet: closet)

        let id = check.buy()

        #expect(id != nil)
        #expect(try records().map(\.itemID) == [id])
    }

    @Test func tappingBoughtItTwiceAddsItOnce() async throws {
        let check = model()
        await check.check(load(photo), closet: closet)

        check.buy()
        check.buy()

        #expect(try records().count == 1)
        #expect(check.purchase == .added)
    }

    @Test func aPhotoAlreadyInTheClosetAddsNothing() async throws {
        let owned = ItemRecord(item: closet[0])
        owned.sourceFingerprint = CaptureModel.fingerprint(of: photo)
        container.mainContext.insert(owned)
        let check = model()
        await check.check(load(photo), closet: closet)

        let id = check.buy()

        #expect(check.purchase == .alreadyKept(.closet(itemID: closet[0].id)))
        #expect(id == closet[0].id, "the piece already in the closet")
        #expect(try records().count == 1)
    }

    @Test func aPhotoWaitingInTheInboxAddsNothing() async throws {
        container.mainContext.insert(CaptureDraft(
            originalImage: photo,
            fingerprint: CaptureModel.fingerprint(of: photo)
        ))
        let check = model()
        await check.check(load(photo), closet: closet)

        #expect(check.buy() == nil)

        #expect(check.purchase == .alreadyKept(.inbox))
        #expect(try records().isEmpty)
    }

    // MARK: A trip's bag

    /// Opened from a trip, Bought it puts the piece in the closet and in the trip's bag.
    @Test func boughtFromATripGoesInItsBag() async throws {
        let check = model()
        let added = Box<[String]>([])
        check.tripBag = bag(joinsWithPurchase: true, added: added)
        await check.check(load(photo), closet: closet)

        let id = try #require(check.buy())

        #expect(added.value == [id])
        #expect(check.bagAdd == .added)
    }

    /// A photo of a piece already in the closet: the bag gets that piece, by its closet id.
    @Test func aPieceAlreadyInTheClosetGoesInTheBagByItsID() async {
        let owned = ItemRecord(item: closet[0])
        owned.sourceFingerprint = CaptureModel.fingerprint(of: photo)
        container.mainContext.insert(owned)
        let check = model()
        let added = Box<[String]>([])
        check.tripBag = bag(joinsWithPurchase: true, added: added)
        await check.check(load(photo), closet: closet)

        check.buy()

        #expect(added.value == [closet[0].id])
    }

    /// A photo waiting in the inbox isn't a closet piece yet: its id never goes in a bag.
    @Test func aPieceInTheInboxStaysOutOfTheBag() async {
        container.mainContext.insert(CaptureDraft(
            originalImage: photo,
            fingerprint: CaptureModel.fingerprint(of: photo)
        ))
        let check = model()
        let added = Box<[String]>([])
        check.tripBag = bag(joinsWithPurchase: true, added: added)
        await check.check(load(photo), closet: closet)

        check.buy()
        check.addToBag()

        #expect(added.value.isEmpty)
        #expect(check.bagAdd == .notYet)
    }

    /// From the Closet, the bag waits for its own button.
    @Test func fromTheClosetTheBagWaitsForItsButton() async throws {
        let check = model()
        let added = Box<[String]>([])
        check.tripBag = bag(joinsWithPurchase: false, added: added)
        await check.check(load(photo), closet: closet)

        let id = try #require(check.buy())
        #expect(added.value.isEmpty)

        check.addToBag()
        #expect(added.value == [id])
        #expect(check.bagAdd == .added)
    }

    @Test func aClosetSaveThatFailsLeavesTheTripAlone() async {
        let check = model(save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let added = Box<[String]>([])
        check.tripBag = bag(joinsWithPurchase: true, added: added)
        await check.check(load(photo), closet: closet)

        #expect(check.buy() == nil)
        check.addToBag()

        #expect(added.value.isEmpty)
    }

    /// The piece is in the closet; the trip couldn't be saved. Adding to the bag can be tried again.
    @Test func aTripThatCantBeSavedCanBeTriedAgain() async {
        let check = model()
        let fails = Box(true)
        check.tripBag = StoreCheckModel.TripBag(name: "your bag", joinsWithPurchase: true) { _ in !fails.value }
        await check.check(load(photo), closet: closet)

        check.buy()
        #expect(check.purchase == .added)
        #expect(check.bagAdd == .failed)

        fails.value = false
        check.addToBag()
        #expect(check.bagAdd == .added)
    }

    private func bag(joinsWithPurchase: Bool, added: Box<[String]>) -> StoreCheckModel.TripBag {
        StoreCheckModel.TripBag(name: "your bag", joinsWithPurchase: joinsWithPurchase) { id in
            added.value.append(id)
            return true
        }
    }

    @Test func aFailedSaveSaysSoAndKeepsTheResult() async throws {
        let fails = Box(true)
        let check = model(save: { context in
            if fails.value {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
        await check.check(load(photo), closet: closet)

        check.buy()

        #expect(check.purchase == .failed)
        #expect(try records().isEmpty, "the record that couldn't be saved is taken back")
        #expect(judgedFit(check) != nil)

        fails.value = false
        check.buy()
        #expect(check.purchase == .added)
        #expect(try records().count == 1)
    }

    /// A lookup that fails isn't "not there": nothing is added, and Bought it can be tapped again.
    @Test func aClosetThatCantBeReadAddsNothing() async throws {
        let fails = Box(true)
        let check = model(lookUpKept: { fingerprint, context in
            if fails.value {
                throw CocoaError(.fileReadUnknown)
            }
            return try StoreCheckModel.whereKept(fingerprint, in: context)
        })
        await check.check(load(photo), closet: closet)

        check.buy()

        #expect(check.purchase == .failed)
        #expect(try records().isEmpty)
        #expect(judgedFit(check) != nil)

        fails.value = false
        check.buy()
        #expect(check.purchase == .added)
        #expect(try records().count == 1)
    }

    /// While edited details are judged, the piece is already the edited one and the verdict the last one's: Bought
    /// it waits, or a pair of sunglasses could be stored under a sweater's verdict.
    @Test func boughtItWaitsWhileEditedDetailsAreJudged() async throws {
        let judging = Gate()
        judging.open(1)
        let check = model(consideringGate: judging)
        await check.check(load(photo), closet: closet)
        var sunglasses = try #require(check.piece)
        sunglasses.category = .accessory
        sunglasses.name = "Sunglasses"
        let edit = Task { await check.edit(sunglasses, closet: closet) }
        await judging.waitForArrivals(2)
        #expect(check.isRejudging)

        check.buy()

        #expect(check.purchase == .notYet)
        #expect(try records().isEmpty)
        judging.open()
        await edit.value
    }

    @Test func aBoughtPieceIsNoLongerEditedHere() async throws {
        let check = model()
        await check.check(load(photo), closet: closet)
        check.buy()
        var edited = try #require(check.piece)
        edited.name = "Renamed"

        await check.edit(edited, closet: closet)

        #expect(check.piece?.name == "Navy crewneck sweater")
        #expect(considered.total == 1)
    }

    // MARK: Check another

    @Test func checkAnotherKeepsTheClosetsBaselineUntilTheClosetChanges() async {
        let check = model()
        await check.check(load(photo), closet: closet)
        check.startOver()
        guard case .choosing = check.step else {
            Issue.record("expected the start, got \(check.step)")
            return
        }
        #expect(check.photo == nil && check.piece == nil && check.purchase == .notYet)

        await check.check(load(Data("another".utf8)), closet: Array(closet.reversed()))
        #expect(baselines.total == 1, "the same closet, in another order")

        var worn = closet
        worn[0].wearCount = 3
        check.startOver()
        await check.check(load(Data("third".utf8)), closet: worn)
        #expect(baselines.total == 2)
    }
}
