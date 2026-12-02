import Testing
@testable import FitEngine

struct PackingTests {
    @Test func fiveDayCityBreak() {
        var trip = Fixtures.days(5, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        trip[3].occasions.append(.date)
        let result = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        #expect(result.items.count <= 12, "\(result.summary)")
        #expect(result.items.count(where: { $0.category == .shoes }) <= 3)
        #expect(result.outfitCount >= 6)
        expectNoTopRepeats(result)
    }

    @Test func tenDayTwoClimateTripWithLaundry() {
        let trip = Fixtures.days(5, weather: Weather(feelsLikeC: 29), occasions: [.casual])
            + Fixtures.days(5, weather: Weather(feelsLikeC: 7, precipitationChance: 0.6), occasions: [.casual], from: 5)
        var options = PackingOptions()
        options.laundryEveryNDays = 5
        let result = PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        // Cold rain: a jacket that keeps water out and shoes that keep feet dry (a warm coat, or a shell over
        // knitwear, both pass; the warmth is checked by `Rules` below).
        for assignment in result.assignments where assignment.dayIndex >= 5 {
            #expect(assignment.outfit?.outfit.outerwear?.waterResistant == true, "\(assignment.outfit?.id ?? "-")")
            #expect(assignment.outfit?.outfit.shoes?.waterResistant == true, "\(assignment.outfit?.id ?? "-")")
        }
        #expect(result.items.count(where: { $0.category == .shoes }) <= options.maxShoes)
        #expect(result.items.count(where: { $0.category == .outerwear }) <= options.maxOuterwear)
        for assignment in result.assignments where assignment.dayIndex >= 5 {
            let context = Fixtures.context(.casual, trip[assignment.dayIndex].weather)
            #expect(assignment.outfit.map { Rules.isValid($0.outfit, context: context) } == true)
        }
    }

    @Test func eventTripCoversFormalDinner() throws {
        var trip = Fixtures.days(3, weather: Weather(feelsLikeC: 18), occasions: [.work])
        trip[2].occasions.append(.formal)
        let result = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        let dinner = try #require(result.assignments.first { $0.occasion == .formal }?.outfit)
        #expect((dinner.outfit.shoes?.formality ?? 0) >= 4)
    }

    @Test func packingIsDeterministic() {
        let trip = Fixtures.days(4, weather: Weather(feelsLikeC: 15), occasions: [.casual, .smartCasual])
        let a = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let b = PackingOptimizer().pack(closet: Fixtures.closet.reversed(), trip: trip)
        #expect(a.items.map(\.id) == b.items.map(\.id))
        #expect(a.assignments.map(\.outfit?.id) == b.assignments.map(\.outfit?.id))
    }

    @Test func essentialsChecklist() {
        let list = Essentials.checklist(days: 10, laundryEveryNDays: 4, occasions: [.beach])
        #expect(list.first { $0.name == "Underwear" }?.count == 5)
        #expect(list.contains { $0.name == "Swimwear" })
    }

    private func expectNoTopRepeats(_ result: PackingResult, sourceLocation: SourceLocation = #_sourceLocation) {
        let bases = result.assignments.compactMap { $0.outfit?.outfit.baseKey }
        #expect(
            bases.count == Set(bases).count,
            "a top was planned twice without laundry",
            sourceLocation: sourceLocation
        )
        #expect(!result.assignments.contains { $0.exceedsWearLimit }, sourceLocation: sourceLocation)
    }
}

struct StatementRotationTests {
    /// A red-trousers capsule worn to every meeting reads as "the same outfit again". Statement pieces rotate like
    /// tops.
    @Test func statementPiecesAreWornAtMostOncePerLaundryCycle() {
        var trip = Fixtures.days(3, weather: Weather(feelsLikeC: 18), occasions: [.work])
        trip[2].occasions.append(.formal)
        let result = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        let statementWears = result.assignments
            .compactMap(\.outfit)
            .flatMap { $0.outfit.items.filter(\.isStatement).map(\.id) }
        #expect(statementWears.count == Set(statementWears).count, "repeated statement pieces: \(statementWears)")
    }
}

struct PackingHistoryTests {
    private let trip: [TripDay] = {
        var trip = Fixtures.days(5, weather: Weather(feelsLikeC: 21), occasions: [.casual])
        trip[3].occasions.append(.date)
        return trip
    }()

    /// A shirt that came home unworn from three trips stays home when the closet has an equal alternative.
    @Test func itemsThatCameHomeUnwornStayHome() {
        // A plain olive henley: the closet's other casual tops can stand in for it. (This was the chambray shirt
        // until matching denim washes were marked down: the bag no longer pairs it with the light jeans.)
        let shirt = Fixtures.item("t14")
        let before = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        #expect(before.items.contains(shirt))

        var options = PackingOptions()
        options.packedUnworn = [shirt.id: 3]
        let after = PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: trip)

        #expect(!after.items.contains(shirt))
        #expect(after.uncovered.isEmpty, "\(after.summary)")
    }

    @Test func unwornHistoryRaisesCost() {
        var options = PackingOptions()
        options.packedUnworn = ["t16": 3]
        let shirt = Fixtures.item("t16")
        #expect(isClose(options.cost(of: shirt), 2 * shirt.packingCost))
        #expect(isClose(options.cost(of: Fixtures.item("t15")), Fixtures.item("t15").packingCost))
    }

    @Test func planForTheOptimizersOwnCapsuleMatchesPacking() {
        let packed = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let replanned = PackingOptimizer().plan(packed: packed.items, trip: trip)
        #expect(replanned.assignments.map(\.outfit?.id) == packed.assignments.map(\.outfit?.id))
        #expect(replanned.outfitCount == packed.outfitCount)
    }

    /// After the user removes a piece, every day is replanned from what's left.
    @Test func planForAnEditedCapsuleOnlyUsesPackedItems() {
        let packed = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip).items
        let edited = packed.filter { $0.id != "t16" }
        let result = PackingOptimizer().plan(packed: edited, trip: trip)

        #expect(result.assignments.count == 6)
        for outfit in result.assignments.compactMap(\.outfit) {
            #expect(outfit.outfit.items.allSatisfy(edited.contains))
        }
    }

    @Test func carryOnPacksFewerShoesAndCoats() {
        let trip = Fixtures.days(5, weather: Weather(feelsLikeC: 12), occasions: [.casual])
            + Fixtures.days(2, weather: Weather(feelsLikeC: 12), occasions: [.formal], from: 5)
        let result = PackingOptimizer(options: .carryOn).pack(closet: Fixtures.closet, trip: trip)
        #expect(result.items.count(where: { $0.category == .shoes }) <= 2)
        #expect(result.items.count(where: { $0.category == .outerwear }) <= 1)
    }
}

/// Rain gear the bag can't hold mustn't cost a fresh top: the packer plans that day without it and still packs a
/// top for every slot.
struct RainGearLimitTests {
    @Test func aDayDressedWithoutRainGearStillGetsItsOwnTop() {
        let shirts = (1 ... 4).map { makeItem("shirt\($0)", .top, ["#F7F7F5"], formality: 3, warmth: 2) }
        var trench = makeItem("trench", .outerwear, ["#C9B08A"], formality: 4, warmth: 3)
        trench.waterResistant = true
        let closet = shirts + [
            makeItem("chinos", .bottom, ["#27324A"], formality: 3, warmth: 2),
            makeItem("trousers", .bottom, ["#8E8E8E"], formality: 3, warmth: 2),
            makeItem("loafers", .shoes, ["#6B4226"], formality: 3, warmth: 2),
            trench,
        ]
        let dry = Weather(feelsLikeC: 20, precipitationChance: 0.1)
        let wet = Weather(feelsLikeC: 20, precipitationChance: 0.7)
        let trip = [
            TripDay(date: Fixtures.startDate, weather: dry, occasions: [.casual]),
            TripDay(date: Fixtures.startDate.addingTimeInterval(86400), weather: wet, occasions: [.smartCasual]),
            TripDay(date: Fixtures.startDate.addingTimeInterval(2 * 86400), weather: dry, occasions: [.casual]),
        ]
        var options = PackingOptions()
        options.maxOuterwear = 0 // the trench can't come

        let result = PackingOptimizer(options: options).pack(closet: closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        #expect(!result.assignments.contains { $0.exceedsWearLimit }, "\(result.summary)")
        #expect(result.items.count(where: { $0.category == .top }) == 3, "\(result.summary)")
    }
}

/// Pieces the user said they'll bring, whatever the plan: the bag is packed around them.
struct MustPackTests {
    private let weather = Weather(feelsLikeC: 21)
    private var trip: [TripDay] {
        var trip = Fixtures.days(5, weather: weather, occasions: [.casual])
        trip[3].occasions.append(.date)
        return trip
    }

    @Test func aFavouriteTopIsPackedAndWorn() throws {
        let before = PackingOptimizer().pack(closet: Fixtures.closet, trip: trip)
        let favourite = try #require(
            Fixtures.closet
                .filter {
                    $0.category == .top && !before.items.contains($0)
                        && Rules.isEligible($0, for: Fixtures.context(.casual, weather))
                }
                .min { $0.id < $1.id }
        )
        var options = PackingOptions()
        options.mustPack = [favourite.id]

        let after = PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: trip)

        #expect(after.items.contains(favourite))
        #expect(after.assignments.contains { $0.outfit?.outfit.items.contains(favourite) == true }, "\(after.summary)")
        #expect(after.uncovered.isEmpty, "\(after.summary)")
    }

    /// Pruning drops pieces no day needs, but not one the user chose.
    @Test func aPieceNoDayNeedsStillComes() throws {
        let contexts = [Fixtures.context(.casual, weather), Fixtures.context(.date, weather)]
        let unneeded = try #require(
            Fixtures.closet
                .filter { item in item.category.isCore && !contexts.contains { Rules.isEligible(item, for: $0) } }
                .min { $0.id < $1.id }
        )
        var options = PackingOptions()
        options.mustPack = [unneeded.id]

        let result = PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: trip)

        #expect(result.items.contains(unneeded))
        #expect(result.uncovered.isEmpty, "\(result.summary)")
    }

    @Test func idsNotInTheClosetAreIgnored() {
        var options = PackingOptions()
        options.mustPack = ["gone"]
        let result = PackingOptimizer(options: options).pack(closet: Fixtures.closet, trip: trip)
        #expect(result.items == PackingOptimizer().pack(closet: Fixtures.closet, trip: trip).items)
    }
}
