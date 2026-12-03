import Foundation
import Testing
@testable import FitEngine

/// Extras on trips: the fewest that finish the most days.
struct ExtrasPackingTests {
    private let scorer = OutfitScorer()

    /// One day of a planned trip: what it's for, the clothes planned for it, and how it feels.
    private struct Day {
        let occasion: Occasion
        let clothes: Outfit
        let feelsLikeC: Double

        init(_ occasion: Occasion, _ clothes: Outfit, _ feelsLikeC: Double) {
            self.occasion = occasion
            self.clothes = clothes
            self.feelsLikeC = feelsLikeC
        }
    }

    /// A planned bag of clothes only: one slot per day, each dressed in the given clothes.
    private func planned(_ days: [Day]) -> (result: PackingResult, trip: [TripDay]) {
        let trip = days.enumerated().map { index, day in
            TripDay(
                date: Fixtures.startDate.addingTimeInterval(Double(index) * 86400),
                weather: Weather(feelsLikeC: day.feelsLikeC),
                occasions: [day.occasion]
            )
        }
        let assignments = days.enumerated().map { index, day in
            let context = OutfitContext(occasion: day.occasion, weather: trip[index].weather, date: trip[index].date)
            return SlotAssignment(
                dayIndex: index,
                date: trip[index].date,
                occasion: day.occasion,
                outfit: ScoredOutfit(outfit: day.clothes, breakdown: scorer.score(day.clothes, context: context)),
                exceedsWearLimit: false
            )
        }
        let clothes = Array(Set(days.flatMap(\.clothes.items))).sorted { $0.id < $1.id }
        return (PackingResult(items: clothes, assignments: assignments, outfitCount: days.count), trip)
    }

    private func extras(in result: PackingResult) -> [String] {
        result.items.filter(\.category.isExtra).map(\.id).sorted()
    }

    private let casual = Wardrobe.clothes()
    private let smart = Wardrobe.clothes(formality: 3)

    @Test func oneBagThatSuitsEveryDayIsAllThatIsPacked() {
        let (result, trip) = planned([Day(.casual, casual, 20), Day(.casual, casual, 20), Day(.smartCasual, smart, 20)])
        let closet = [
            Wardrobe.extra("b everyday bag", .bag, formality: 3),
            Wardrobe.extra("a beach tote", .bag, formality: 1),
            Wardrobe.extra("c second bag", .bag, formality: 3),
        ]

        let finished = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: finished) == ["b everyday bag"])
        #expect(finished.assignments.allSatisfy { $0.outfit?.outfit.extras.map(\.id) == ["b everyday bag"] })
        #expect(finished.outfitCount == result.outfitCount)
        #expect(finished.assignments.map(\.outfit?.id) == result.assignments.map(\.outfit?.id))
        #expect(finished.assignments.map(\.outfit?.score) == result.assignments.map(\.outfit?.score))
    }

    /// The everyday bag suits four days and would be a greedy first pick, leaving one day without a bag whichever
    /// comes second; the beach tote and the dress bag between them cover all six.
    @Test func aPairThatCoversEveryDayBeatsTheBagThatCoversMost() {
        let suit = Wardrobe.clothes(shoes: Wardrobe.black, formality: 4)
        let (result, trip) = planned([
            Day(.beach, Wardrobe.clothes(formality: 1), 28), Day(.casual, casual, 20), Day(.casual, casual, 20),
            Day(.work, smart, 20), Day(.work, smart, 20), Day(.formal, suit, 20),
        ])
        let everyday = Wardrobe.extra("a everyday bag", .bag, formality: 3)
        let tote = Wardrobe.extra("b beach tote", .bag, formality: 1)
        let dress = Wardrobe.extra("c dress bag", .bag, Wardrobe.black, formality: 4)
        let optimizer = PackingOptimizer()

        let alone = optimizer.finished(result, trip: trip, profile: nil, choosingFrom: [everyday])
        let finished = optimizer.finished(result, trip: trip, profile: nil, choosingFrom: [everyday, tote, dress])

        #expect(alone.assignments.count { $0.outfit?.outfit.extras.isEmpty == false } == 4)
        #expect(extras(in: finished) == ["b beach tote", "c dress bag"])
        #expect(finished.assignments.allSatisfy { $0.outfit?.outfit.extras.count == 1 })
    }

    /// Three days that each take a different bag: the gym bag is the only sporty one, the dress bag the only dressy
    /// one, and training gear doesn't mix with the soft beach clothes.
    @Test func noMoreThanTwoOfAKindArePackedAutomatically() {
        let tagged = { (clothes: Outfit, style: StyleTag) in
            Outfit(items: clothes.items.map { item in
                var item = item
                item.styleTags = [style]
                return item
            })
        }
        let (result, trip) = planned([
            Day(.beach, tagged(Wardrobe.clothes(formality: 1), .romantic), 28),
            Day(.sport, tagged(Wardrobe.clothes(formality: 1), .sporty), 20),
            Day(.formal, Wardrobe.clothes(shoes: Wardrobe.black, formality: 4), 20),
        ])
        let closet = [
            Wardrobe.extra("beach tote", .bag, formality: 1, styles: [.boho]),
            Wardrobe.extra("gym bag", .bag, Wardrobe.black, formality: 1, styles: [.sporty]),
            Wardrobe.extra("dress bag", .bag, Wardrobe.black, formality: 4),
        ]

        let finished = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: finished).count == 2)
        #expect(finished.assignments.count { $0.outfit?.outfit.extras.isEmpty == false } == 2)
    }

    @Test func extrasTheUserIsBringingStayAndCountFirst() {
        var (result, trip) = planned([Day(.casual, casual, 20), Day(.casual, casual, 20)])
        let brought = [
            Wardrobe.extra("my tote", .bag),
            Wardrobe.extra("my other tote", .bag),
            Wardrobe.extra("my evening bag", .bag, formality: 5),
        ]
        result.items += brought
        let closet = [Wardrobe.extra("a better bag", .bag), Wardrobe.extra("belt", .belt, Wardrobe.brown)]

        let finished = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: finished) == ["belt", "my evening bag", "my other tote", "my tote"])
        #expect(finished.assignments.allSatisfy { $0.outfit?.outfit.extras.map(\.id) == ["my other tote", "belt"] })
    }

    @Test func aBagEditedByHandWearsOnlyWhatIsInIt() {
        var (result, trip) = planned([Day(.casual, casual, 20), Day(.casual, casual, 20)])
        result.items.append(Wardrobe.extra("belt", .belt, Wardrobe.brown))

        let finished = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: nil)

        #expect(extras(in: finished) == ["belt"])
        #expect(finished.assignments.allSatisfy { $0.outfit?.outfit.extras.map(\.id) == ["belt"] })
    }

    @Test func eachDayIsFinishedInItsOwnWeather() {
        let (result, trip) = planned([Day(.casual, casual, 6), Day(.casual, casual, 9.5), Day(.casual, casual, 15)])
        let closet = [
            Wardrobe.extra("beanie", .hat, Wardrobe.grey, warmth: 4),
            Wardrobe.extra("scarf", .scarf, Wardrobe.grey, warmth: 4),
        ]

        let finished = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: finished) == ["beanie", "scarf"])
        #expect(finished.assignments.map { $0.outfit?.outfit.extras.map(\.id) } == [["beanie", "scarf"], ["scarf"], []])
    }

    @Test func aFullBagTakesNoAutomaticExtras() {
        let (result, trip) = planned([Day(.casual, casual, 20)])
        var options = PackingOptions()
        options.maxItems = result.items.count + 1
        let closet = [Wardrobe.extra("tote", .bag), Wardrobe.extra("belt", .belt, Wardrobe.brown)]

        let finished = PackingOptimizer(options: options)
            .finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: finished) == ["tote"], "room for one: the first kind in the finishing order that suits")
    }

    /// A cold casual day that all six kinds could finish, with room for five pieces: the kinds are taken in the
    /// finishing order, so the watch gets the last place and the ring stays home. A ring the user brings stays
    /// whatever the limit, and then it's the watch that finds no room.
    @Test func withAllSixKindsTheLastPlaceGoesInFinishingOrderAndBroughtPiecesStay() {
        let (result, trip) = planned([Day(.casual, casual, 5)])
        let ring = Wardrobe.extra("ring", .jewelry, Wardrobe.grey)
        let closet = [
            Wardrobe.extra("scarf", .scarf, Wardrobe.grey, warmth: 4),
            Wardrobe.extra("beanie", .hat, Wardrobe.grey, warmth: 4),
            Wardrobe.extra("tote", .bag),
            Wardrobe.extra("belt", .belt, Wardrobe.brown),
            Wardrobe.extra("watch", .watch, Wardrobe.grey),
            ring,
        ]
        var options = PackingOptions()
        options.maxItems = result.items.count + 5
        let packer = PackingOptimizer(options: options)

        let unlimited = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)
        #expect(extras(in: unlimited) == ["beanie", "belt", "ring", "scarf", "tote", "watch"])

        let limited = packer.finished(result, trip: trip, profile: nil, choosingFrom: closet)
        #expect(extras(in: limited) == ["beanie", "belt", "scarf", "tote", "watch"])
        #expect(limited.items.count == options.maxItems)

        var bringing = result
        bringing.items.append(ring)
        let withTheRing = packer.finished(bringing, trip: trip, profile: nil, choosingFrom: closet)
        #expect(extras(in: withTheRing) == ["beanie", "belt", "ring", "scarf", "tote"])
        #expect(withTheRing.assignments.first?.outfit?.outfit.extras.contains(ring) == true)
    }

    @Test func aBagThatKeepsComingHomeUnwornLosesToItsTwin() {
        let (result, trip) = planned([Day(.casual, casual, 20)])
        var options = PackingOptions()
        options.packedUnworn = ["a tote": 2]
        let closet = [Wardrobe.extra("a tote", .bag), Wardrobe.extra("b tote", .bag)]

        let usual = PackingOptimizer().finished(result, trip: trip, profile: nil, choosingFrom: closet)
        let wiser = PackingOptimizer(options: options).finished(result, trip: trip, profile: nil, choosingFrom: closet)

        #expect(extras(in: usual) == ["a tote"])
        #expect(extras(in: wiser) == ["b tote"])
    }

    // MARK: Whole trips

    private let tripExtras = [
        Wardrobe.extra("x-tote", .bag, Wardrobe.beige),
        Wardrobe.extra("x-brown belt", .belt, Wardrobe.brown),
        Wardrobe.extra("x-black belt", .belt, Wardrobe.black),
        Wardrobe.extra("x-beanie", .hat, Wardrobe.grey, warmth: 4),
    ]

    @Test func packingChoosesTheSameClothesWithOrWithoutExtrasInTheCloset() {
        var trip = Fixtures.days(5, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        trip[3].occasions.append(.date)

        let plain = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let finished = PackingOptimizer().pack(closet: Fixtures.closet + tripExtras, trip: trip)
        let again = PackingOptimizer().pack(closet: (Fixtures.closet + tripExtras).reversed(), trip: trip)

        #expect(finished.items.filter { $0.category.isCore } == plain.items)
        #expect(finished.assignments.map(\.outfit?.id) == plain.assignments.map(\.outfit?.id))
        #expect(finished.outfitCount == plain.outfitCount)
        #expect(extras(in: finished).contains("x-tote"))
        #expect(!extras(in: finished).contains("x-beanie"), "nobody packs a beanie for 21°")
        #expect(finished.items == again.items)
        #expect(finished.assignments.map(\.outfit) == again.assignments.map(\.outfit))
    }

    @Test func anExtraTheUserBringsIsPackedAndWorn() {
        let trip = Fixtures.days(3, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        var options = PackingOptions()
        options.mustPack = ["x-black belt"]

        let result = PackingOptimizer(options: options).pack(closet: Fixtures.closet + tripExtras, trip: trip)

        #expect(extras(in: result).contains("x-black belt"))
        #expect(!extras(in: result).contains("x-brown belt"), "the belt they're bringing does the job")
        #expect(result.assignments.contains { $0.outfit?.outfit.extras.contains { $0.id == "x-black belt" } == true })
        #expect(result.uncovered.isEmpty)
    }

    /// A bag the user is bringing must not take a shirt's place under an item limit (Codex review, 2026-12-03).
    @Test func anExtraTheUserBringsDoesNotTakeTheClothesRoom() {
        let clothes = Wardrobe.clothes()
        let tote = Wardrobe.extra("tote", .bag)
        let trip = Fixtures.days(1, weather: Weather(feelsLikeC: 20), occasions: [.casual])
        var options = PackingOptions()
        options.maxItems = 3
        options.mustPack = ["tote"]

        let result = PackingOptimizer(options: options).pack(closet: clothes.items + [tote], trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        #expect(result.items.map(\.id).sorted() == ["bottom", "shoes", "top", "tote"])
        #expect(result.assignments.first?.outfit?.outfit.extras == [tote])
    }

    @Test func replanningWithoutTheBagTakesItOffEveryDay() {
        let trip = Fixtures.days(3, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        let packed = PackingOptimizer().pack(closet: Fixtures.closet + tripExtras, trip: trip)
        #expect(packed.assignments.contains { $0.outfit?.outfit.extras.contains { $0.id == "x-tote" } == true })

        let replanned = PackingOptimizer().plan(packed: packed.items.filter { $0.id != "x-tote" }, trip: trip)

        #expect(!extras(in: replanned).contains("x-tote"))
        #expect(replanned.assignments.allSatisfy { $0.outfit?.outfit.extras.contains { $0.id == "x-tote" } != true })
        #expect(replanned.assignments.map(\.outfit?.id) == packed.assignments.map(\.outfit?.id))
    }

    @Test func aStatementBagIsNotWornOncePerCycle() {
        var bag = Wardrobe.extra("bag", .bag, Wardrobe.red)
        bag.isStatement = true
        var trousers = makeItem("trousers", .bottom, [Wardrobe.red], statement: true)
        trousers.isStatement = true

        #expect(!bag.isWornOncePerCycle)
        #expect(trousers.isWornOncePerCycle)
        #expect(makeItem("top", .top, [Wardrobe.white]).isWornOncePerCycle)
        #expect(!makeItem("jeans", .bottom, [Wardrobe.navy]).isWornOncePerCycle)
    }
}
