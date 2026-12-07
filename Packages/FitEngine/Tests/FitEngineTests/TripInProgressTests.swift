import Testing
@testable import FitEngine

/// A piece added during a trip goes into one slot, the soonest that suits it, and nothing else moves.
struct TripInProgressTests {
    private let mild = Weather(feelsLikeC: 21)
    private let bag = ["t01", "t04", "b01", "b04", "s01", "t07"].map(Fixtures.item)
    private let oxford = Fixtures.item("t07")

    private func slot(_ day: Int, _ ids: [String] = [], worn: Bool = false) -> TripSlot {
        TripSlot(dayIndex: day, occasion: .casual, items: ids.map(Fixtures.item), isWorn: worn)
    }

    private func packer(laundryEvery days: Int? = nil) -> PackingOptimizer {
        var options = PackingOptions()
        options.laundryEveryNDays = days
        return PackingOptimizer(options: options)
    }

    private var fourDays: [TripSlot] {
        [
            slot(0, ["t01", "b01", "s01"], worn: true),
            slot(1, ["t04", "b04", "s01"]),
            slot(2, ["t01", "b04", "s01"]),
            slot(3, ["t04", "b01", "s01"]),
        ]
    }

    @Test func theSoonestSlotTheBagCanDressWithThePieceGetsIt() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])

        let choice = try #require(packer().soonestSlot(for: oxford, in: fourDays, trip: trip, bag: bag, fromDay: 1))

        #expect(choice.slot == 1)
        #expect(choice.outfit.outfit.contains(oxford))
        #expect(choice.outfit.score >= PackingOptions().scoreThreshold)
        #expect(choice.outfit.outfit.items.allSatisfy(bag.contains))
    }

    @Test func wornSlotsAndDaysGoneByAreSkipped() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        var slots = fourDays
        slots[0].isWorn = false
        slots[1].isWorn = true

        let fromTheStart = try #require(packer().soonestSlot(for: oxford, in: slots, trip: trip, bag: bag, fromDay: 1))
        let fromDayThree = try #require(packer().soonestSlot(for: oxford, in: slots, trip: trip, bag: bag, fromDay: 3))

        #expect(fromTheStart.slot == 2, "day 0 has gone by, and day 1 was worn")
        #expect(fromDayThree.slot == 3)
    }

    @Test func startingAtASlotComesBackRoundToTheOnesBefore() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let packer = packer()

        let next = packer.soonestSlot(for: oxford, in: fourDays, trip: trip, bag: bag, fromDay: 1, startingAt: 2)
        let round = packer.soonestSlot(for: oxford, in: fourDays, trip: trip, bag: bag, fromDay: 1, startingAt: 4)

        #expect(next?.slot == 2)
        #expect(round?.slot == 1)
    }

    /// The oxford was already worn this cycle: a top is worn once before the wash, so only the next cycle can have it.
    @Test func aTopWornEarlierInTheCycleWaitsForTheWash() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        var slots = fourDays
        slots[0].items = ["t07", "b01", "s01"].map(Fixtures.item)

        let noLaundry = packer().soonestSlot(for: oxford, in: slots, trip: trip, bag: bag, fromDay: 1)
        let washedEveryTwoDays = packer(laundryEvery: 2)
            .soonestSlot(for: oxford, in: slots, trip: trip, bag: bag, fromDay: 1)

        #expect(noLaundry == nil)
        #expect(washedEveryTwoDays?.slot == 2)
    }

    /// Dark jeans are worn on every other day of the cycle, as often as trousers go before the wash.
    @Test func aBottomAtItsWearLimitIsLeftOut() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let slots = [
            slot(0, ["t01", "b01", "s01"], worn: true),
            slot(1, ["t04", "b01", "s01"]),
            slot(2, ["t08", "b01", "s01"]),
            slot(3, ["t03", "b04", "s01"]),
        ]
        let jeansOnly = bag.filter { $0.id != "b04" }

        let withJeansOnly = packer().outfit(forSlot: 3, of: slots, trip: trip, bag: jeansOnly, including: oxford)
        let withChinos = try #require(packer().outfit(forSlot: 3, of: slots, trip: trip, bag: bag, including: oxford))

        #expect(withJeansOnly == nil)
        #expect(withChinos.outfit.bottom?.id == "b04")
    }

    /// On a rainy day the bag's rain shell goes on: a field jacket that lets water in waits for a dry day.
    @Test func aRainyDayWearsTheRainGearTheBagHas() throws {
        let cool = Weather(feelsLikeC: 12)
        let rainy = Weather(feelsLikeC: 12, precipitationChance: 0.8)
        let trip = Fixtures.days(1, weather: cool, occasions: [.casual])
            + Fixtures.days(1, weather: rainy, occasions: [.casual], from: 1)
            + Fixtures.days(1, weather: cool, occasions: [.casual], from: 2)
        let fieldJacket = Fixtures.item("o07")
        let coolBag = ["t14", "t18", "b01", "b04", "s01", "o06", "o07"].map(Fixtures.item)
        let slots = [slot(0, ["t14", "b01", "s01", "o06"], worn: true), slot(1), slot(2)]

        let choice = try #require(packer().soonestSlot(
            for: fieldJacket,
            in: slots,
            trip: trip,
            bag: coolBag,
            fromDay: 1
        ))
        let rainyDay = try #require(packer().outfit(forSlot: 1, of: slots, trip: trip, bag: coolBag))

        #expect(choice.slot == 2)
        #expect(choice.outfit.outfit.outerwear == fieldJacket)
        #expect(rainyDay.outfit.outerwear?.waterResistant == true)
    }

    @Test func nothingWhenTheBagHasNothingThatGoesWithIt() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let gown = Fixtures.item("d04")

        #expect(packer().soonestSlot(for: gown, in: fourDays, trip: trip, bag: bag + [gown], fromDay: 1) == nil)
    }

    /// A piece waiting for a day but repacked out of the bag since: nothing can be planned with it.
    @Test func aPieceNoLongerInTheBagHasNoSlot() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let withoutOxford = bag.filter { $0 != oxford }

        #expect(packer().soonestSlot(for: oxford, in: fourDays, trip: trip, bag: withoutOxford, fromDay: 1) == nil)
        #expect(packer().outfit(forSlot: 1, of: fourDays, trip: trip, bag: withoutOxford, including: oxford) == nil)
    }

    /// In the bag, so the answer isn't the one for a piece that's left the bag.
    @Test func aPieceThatIsNeverWornHasNoSlot() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let sunglasses = makeItem("a1", .accessory, ["#111111"])
        let packed = bag + [sunglasses]

        #expect(packer().soonestSlot(for: sunglasses, in: fourDays, trip: trip, bag: packed, fromDay: 1) == nil)
    }

    @Test func theSameBagAndDaysGiveTheSameAnswer() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])

        let first = packer().soonestSlot(for: oxford, in: fourDays, trip: trip, bag: bag, fromDay: 1)
        let again = packer().soonestSlot(for: oxford, in: fourDays, trip: trip, bag: bag.reversed(), fromDay: 1)

        #expect(first?.slot == again?.slot)
        #expect(first?.outfit.outfit.compositionID == again?.outfit.outfit.compositionID)
    }

    // MARK: Leaving a piece behind

    @Test func aSlotThatLostItsTopGetsAnotherOutfitFromTheBag() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let withoutNavyTee = bag.filter { $0.id != "t04" }

        let redressed = try #require(packer().redressed(slot: 1, of: fourDays, trip: trip, bag: withoutNavyTee))

        #expect(!redressed.outfit.items.contains { $0.id == "t04" })
        #expect(redressed.outfit.items.allSatisfy(withoutNavyTee.contains))
    }

    /// No laundry, and every other top is planned on another day: taking out the one top a day to come wears
    /// leaves it dressed in the outfit that repeats least, as packing does, not bare.
    @Test func aSlotWithNoFreshTopLeftRepeatsTheLeastWornRatherThanGoingBare() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let slots = [
            slot(0, ["t01", "b01", "s01"], worn: true),
            slot(1, ["t04", "b04", "s01"]),
            slot(2, ["t07", "b01", "s01"]),
            slot(3, ["t08", "b04", "s01"]),
        ]
        let withoutBlueOxford = ["t01", "t04", "t07", "b01", "b04", "s01"].map(Fixtures.item)

        let redressed = try #require(packer().redressed(slot: 3, of: slots, trip: trip, bag: withoutBlueOxford))

        #expect(redressed.score >= PackingOptions().scoreThreshold)
        #expect(redressed.outfit.items.allSatisfy(withoutBlueOxford.contains))
        #expect(["t01", "t04", "t07"].contains(redressed.outfit.top?.id ?? ""), "a top worn on another day")
    }

    /// A new piece is offered only where it keeps the laundry limits: never in an outfit that repeats a top. Day 3
    /// is the only one left, and both tops are worn on the days before it.
    @Test func anOfferNeverRepeatsATop() {
        let trip = Fixtures.days(3, weather: mild, occasions: [.casual])
        let slots = [
            slot(0, ["t01", "b01", "s01"], worn: true),
            slot(1, ["t04", "b04", "s01"], worn: true),
            slot(2, ["t01", "b04", "s01"]),
        ]
        let chinos = Fixtures.item("b05")
        let tight = ["t01", "t04", "b01", "b04", "b05", "s01"].map(Fixtures.item)

        #expect(packer().soonestSlot(for: chinos, in: slots, trip: trip, bag: tight, fromDay: 2) == nil)
    }

    @Test func aSlotThatLostOnlyAnExtraKeepsItsClothes() throws {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let tote = makeItem("x1", .bag, ["#1A1A1A"])
        var slots = fourDays
        slots[1].items.append(tote)

        let redressed = try #require(packer().redressed(slot: 1, of: slots, trip: trip, bag: bag))

        #expect(redressed.outfit.items.map(\.id).sorted() == ["b04", "s01", "t04"])
        #expect(!redressed.outfit.contains(tote))
    }

    // MARK: What the bag can do

    /// A day the bag can't dress: the closet at home has what it takes, or it doesn't.
    @Test func whetherTheClosetCouldDressASlotTheBagCant() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let noShoes = bag.filter { $0.category != .shoes }

        #expect(packer().outfit(forSlot: 1, of: fourDays, trip: trip, bag: noShoes) == nil)
        #expect(packer().closetCouldDress(slot: 1, of: fourDays, trip: trip, bag: noShoes, closet: Fixtures.closet))
        #expect(!packer().closetCouldDress(slot: 1, of: fourDays, trip: trip, bag: noShoes, closet: noShoes))
    }

    @Test func theOutfitCountFollowsTheBag() {
        let trip = Fixtures.days(4, weather: mild, occasions: [.casual])
        let count = { (bag: [Item]) in packer().outfitCount(packed: bag, trip: trip) }

        #expect(count(bag + [Fixtures.item("t08")]) > count(bag), "another shirt makes more outfits")
        #expect(count(bag.filter { $0.category != .shoes }) == 0, "nothing is an outfit without shoes")
        #expect(count(bag) == packer().plan(packed: bag, trip: trip).outfitCount, "counted as packing counts")
    }

    /// Colder than anything in the closet: a day that lost its jacket is dressed in the warmest left in the bag,
    /// marked not warm enough, as packing dresses such a day. When the closet at home could dress it, it's left
    /// bare instead: the bag is short, not the closet.
    @Test func aDayColderThanTheClosetGetsTheWarmestTheBagHas() throws {
        let trip = Fixtures.days(1, weather: Weather(feelsLikeC: -2), occasions: [.casual])
        let slots = [slot(0, ["t18", "b01", "s02", "o05"])]
        let bag = ["t01", "b01", "s02"].map(Fixtures.item)

        let fromThisCloset = try #require(packer().redressed(slot: 0, of: slots, trip: trip, bag: bag, closet: bag))
        let fromAFullCloset = packer().redressed(slot: 0, of: slots, trip: trip, bag: bag, closet: Fixtures.closet)

        #expect(!fromThisCloset.isWarmEnough)
        #expect(fromThisCloset.outfit.items.allSatisfy(bag.contains))
        #expect(fromAFullCloset == nil)
    }
}
