import Testing
@testable import FitEngine

/// Nadav, 2026-12-08, on a relaxed fleece suggested under a regular work jacket: "How does a fleece relaxed fit can be
/// under a work jacket regular fit". And: "a loose shirt can be under a normal fit jacket". A mid layer is judged
/// against the jacket over it; a top never is.
struct LayerFitTests {
    private let tee = makeItem("tee", .top, ["#7E7C78"], warmth: 1)
    private let jeans = makeItem("jeans", .bottom, ["#6E8DB5"], warmth: 3)
    private let sneakers = makeItem("sneakers", .shoes, ["#F2F0EA"], warmth: 2)
    private let cold = Fixtures.context(.casual, Weather(feelsLikeC: 5))

    private func hoodie(_ fit: Fit, id: String = "hoodie") -> Item {
        makeItem(id, .midLayer, ["#B9D49C"], warmth: 3, fit: fit)
    }

    private func jacket(_ fit: Fit) -> Item {
        makeItem("jacket", .outerwear, ["#EDCF73"], warmth: 2, fit: fit)
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let top: Fit
        let layer: Fit?
        let jacket: Fit?
        let expected: Double

        var testDescription: String {
            "\(top) top, \(layer.map { "\($0)" } ?? "no") layer, \(jacket.map { "\($0)" } ?? "no") jacket"
        }
    }

    @Test(arguments: [
        Case(top: .regular, layer: .regular, jacket: .regular, expected: 1),
        Case(top: .regular, layer: .slim, jacket: .regular, expected: 1),
        Case(top: .regular, layer: .relaxed, jacket: .relaxed, expected: 1),
        Case(top: .regular, layer: .relaxed, jacket: .oversized, expected: 1),
        Case(top: .regular, layer: .relaxed, jacket: .regular, expected: 0.5),
        Case(top: .regular, layer: .regular, jacket: .slim, expected: 0.5),
        Case(top: .regular, layer: .oversized, jacket: .relaxed, expected: 0.5),
        Case(top: .regular, layer: .oversized, jacket: .regular, expected: 0),
        Case(top: .regular, layer: .relaxed, jacket: .slim, expected: 0),
        // A loose shirt under a normal fit jacket is fine.
        Case(top: .relaxed, layer: nil, jacket: .regular, expected: 1),
        Case(top: .oversized, layer: nil, jacket: .regular, expected: 1),
        // The top is never judged, whatever is over it.
        Case(top: .oversized, layer: .slim, jacket: nil, expected: 1),
    ])
    func aMidLayerIsJudgedAgainstTheJacketOverIt(_ example: Case) {
        let top = makeItem("top", .top, ["#7E7C78"], warmth: 1, fit: example.top)
        let outfit = Outfit(
            items: [top, jeans, sneakers] + [example.layer.map { hoodie($0) }, example.jacket.map(jacket)]
                .compactMap(\.self)
        )
        #expect(OutfitScorer.layerFit(outfit) == example.expected)
    }

    private func stack(_ layer: Fit, scorer: OutfitScorer = OutfitScorer()) -> ScoreBreakdown {
        scorer.score(Outfit(items: [tee, hoodie(layer), jacket(.regular), jeans, sneakers]), context: cold)
    }

    /// One cut looser takes half the points from the order, and nothing from the match: the label is the same.
    @Test func aLooseLayerMovesTheOrderNotTheMatch() {
        let fitting = stack(.regular)
        let loose = stack(.relaxed)

        #expect(fitting.layerFit == 1)
        #expect(loose.layerFit == 0.5)
        #expect(loose.total == fitting.total)
        #expect(MatchRating(score: loose.total) == MatchRating(score: fitting.total))
        #expect(isClose(fitting.ranked - loose.ranked, ScoreWeights().layerFitPoints / 2, tolerance: 1e-9))
    }

    /// Two cuts looser takes the full points, not half again.
    @Test func twoCutsLooserTakeAllThePoints() {
        let fitting = stack(.regular)
        let oversized = stack(.oversized)

        #expect(oversized.layerFit == 0)
        #expect(oversized.total == fitting.total)
        #expect(isClose(fitting.ranked - oversized.ranked, ScoreWeights().layerFitPoints, tolerance: 1e-9))
    }

    /// The points are the only thing the loose layer changes, so with none the order is as before, and the score
    /// (what thresholds and labels read) is the same either way.
    @Test func withoutItsPointsALooseLayerChangesNothing() {
        var weights = ScoreWeights()
        weights.layerFitPoints = 0
        let without = stack(.relaxed, scorer: OutfitScorer(weights: weights))

        #expect(without.total == stack(.relaxed).total)
        #expect(without.ranked == stack(.regular, scorer: OutfitScorer(weights: weights)).ranked)
    }

    /// Both hoodies are warm enough under the jacket; the one that sits under it wins.
    @Test func aBetterFittingStackWins() throws {
        // Ties are broken by a hash of the outfit's id and the day; these ids give a tie to the loose one.
        let closet = [
            tee,
            hoodie(.relaxed, id: "b-hoodie"),
            hoodie(.regular, id: "a-hoodie"),
            jacket(.regular),
            jeans,
            sneakers,
        ]
        let suggestions = OutfitGenerator().suggest(from: closet, context: cold)
        let stacked = try #require(suggestions.first { $0.outfit.midLayer != nil && $0.outfit.outerwear != nil })
        #expect(stacked.outfit.midLayer?.fit == .regular, "\(suggestions.map(\.id))")
    }

    /// Nadav's own 5° outfit (`RulesTests.everyLayerHasToEarnItsPlaceEvenOnACoolDay`): the relaxed hoodie under the
    /// regular jacket is the only warm stack he has, so it is still suggested, not swapped for a too-cold one.
    @Test func theOnlyWarmStackStays() throws {
        let closet = [tee, hoodie(.relaxed), jacket(.regular), jeans, sneakers]
        let suggestions = OutfitGenerator().suggest(from: closet, context: cold)
        let stacked = try #require(suggestions.first { $0.outfit.midLayer != nil && $0.outfit.outerwear != nil })
        #expect(stacked.isWarmEnough)
        #expect(Rules.violations(of: stacked.outfit, context: cold).isEmpty)
        #expect(stacked.breakdown.layerFit == 0.5)
    }

    /// The packer keeps outfits at or above its threshold; a cold weekend from the same closet is still dressed in
    /// the stack.
    @Test func aColdTripIsStillDressedInTheOnlyWarmStack() {
        let closet = [tee, hoodie(.relaxed), jacket(.regular), jeans, sneakers]
        let trip = Fixtures.days(2, weather: Weather(feelsLikeC: 5), occasions: [.casual])
        let result = PackingOptimizer().pack(closet: closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        #expect(result.tooCold.isEmpty, "\(result.summary)")
        for assignment in result.assignments {
            let outfit = assignment.outfit?.outfit
            #expect(outfit?.midLayer?.id == "hoodie" && outfit?.outerwear?.id == "jacket", "\(outfit?.id ?? "-")")
            #expect((assignment.outfit?.score ?? 0) >= PackingOptions().scoreThreshold)
        }
    }

    /// Packing reads the match, never the order: a threshold between the stack's ranked score and its total still
    /// lets it dress the days.
    @Test func packingReadsTheMatchNotTheOrder() {
        let stacked = stack(.relaxed)
        #expect(stacked.ranked < stacked.total)
        var options = PackingOptions()
        options.scoreThreshold = (stacked.ranked + stacked.total) / 2
        let closet = [tee, hoodie(.relaxed), jacket(.regular), jeans, sneakers]
        let trip = Fixtures.days(2, weather: Weather(feelsLikeC: 5), occasions: [.casual])
        let result = PackingOptimizer(options: options).pack(closet: closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary)")
        #expect(result.tooCold.isEmpty, "\(result.summary)")
        for assignment in result.assignments {
            #expect(
                (assignment.outfit?.rankScore ?? .infinity) < options.scoreThreshold,
                "the order alone would drop it"
            )
        }
    }

    // MARK: Set aside where it could cost warmth or a day

    /// Nothing is warm enough at 4°: the warmest stack comes first, even though its layer is two cuts looser than
    /// its coat. The points must not put a colder outfit first, as stated taste must not.
    @Test func theColdFallbackPutsTheWarmerStackFirst() {
        let freezing = Fixtures.context(.casual, Weather(feelsLikeC: 4))
        let layer = makeItem("layer", .midLayer, ["#B9D49C"], warmth: 3, fit: .oversized)
        let warmer = makeItem("b-coat", .outerwear, ["#EDCF73"], warmth: 2, fit: .regular)
        let colder = makeItem("a-coat", .outerwear, ["#EDCF73"], warmth: 1, fit: .oversized)
        // Both stacks score the same and the tie goes by a hash of the outfit and the day; these ids give it to the
        // warmer one.
        let closet = [tee, layer, warmer, colder, jeans, sneakers]
        var weights = ScoreWeights()
        weights.layerFitPoints = 0
        let withoutPoints = OutfitGenerator(scorer: OutfitScorer(weights: weights))
        let generator = OutfitGenerator()

        let before = withoutPoints.warmestFallback(from: closet, context: freezing, mustInclude: nil, beam: 60)
        #expect(before.first?.outfit.outerwear?.id == "b-coat", "without the points the warmer stack comes first")
        let fallback = generator.warmestFallback(from: closet, context: freezing, mustInclude: nil, beam: 60)
        #expect(fallback.first?.outfit.outerwear?.id == "b-coat", "\(fallback.map(\.id))")
        let suggested = generator.suggest(from: closet, context: freezing)
        #expect(suggested.first?.isWarmEnough == false)
        #expect(suggested.first?.outfit.outerwear?.id == "b-coat", "\(suggested.map(\.id))")
    }

    /// A carry-on takes one coat. At 5° either coat makes a warm stack; at 4° only the slim one does. The points
    /// prefer the oversized coat over the oversized layer for the 5° day, and must not leave the 4° day undressed.
    @Test func theLayerPointsNeverCostATripDayItsOutfit() {
        let tees = [makeItem("tee1", .top, ["#7E7C78"], warmth: 1), makeItem("tee2", .top, ["#7E7C78"], warmth: 1)]
        let layer = makeItem("layer", .midLayer, ["#B9D49C"], warmth: 3, fit: .oversized)
        let slim = makeItem("a-coat", .outerwear, ["#EDCF73"], warmth: 3, fit: .slim)
        let oversized = makeItem("b-coat", .outerwear, ["#EDCF73"], warmth: 2, fit: .oversized)
        let closet = tees + [layer, slim, oversized, jeans, sneakers]
        let trip = [
            TripDay(date: Fixtures.startDate, weather: Weather(feelsLikeC: 5), occasions: [.casual]),
            TripDay(
                date: Fixtures.startDate.addingTimeInterval(86400),
                weather: Weather(feelsLikeC: 4),
                occasions: [.casual]
            ),
        ]
        let result = PackingOptimizer(options: .carryOn).pack(closet: closet, trip: trip)

        #expect(result.uncovered.isEmpty, "\(result.summary) \(result.items.map(\.id))")
        #expect(result.tooCold.isEmpty, "\(result.summary)")
    }

    private var carryOnTrip: [TripDay] {
        [
            TripDay(date: Fixtures.startDate, weather: Weather(feelsLikeC: 5), occasions: [.casual]),
            TripDay(
                date: Fixtures.startDate.addingTimeInterval(86400),
                weather: Weather(feelsLikeC: 4),
                occasions: [.casual]
            ),
        ]
    }

    private var withoutPoints: OutfitGenerator {
        var weights = ScoreWeights()
        weights.layerFitPoints = 0
        return OutfitGenerator(scorer: OutfitScorer(weights: weights))
    }

    /// Someone who likes fitted cuts got the slim coat, which dresses both days, from their taste alone. The points
    /// prefer the oversized coat over the oversized layer; they must not take that bag away from them.
    @Test func theLayerPointsNeverUndoWhatTasteChoseForTheBag() {
        let tees = [makeItem("tee1", .top, ["#7E7C78"], warmth: 1), makeItem("tee2", .top, ["#7E7C78"], warmth: 1)]
        let layer = makeItem("layer", .midLayer, ["#B9D49C"], warmth: 3, fit: .oversized)
        let oversized = makeItem("a-coat", .outerwear, ["#EDCF73"], warmth: 2, fit: .oversized)
        let slim = makeItem("b-coat", .outerwear, ["#EDCF73"], warmth: 3, fit: .slim)
        let closet = tees + [layer, oversized, slim, jeans, sneakers]
        let profile = StyleProfile(preferences: StylePreferences(fit: .fitted))

        let before = PackingOptimizer(generator: withoutPoints, options: .carryOn)
            .pack(closet: closet, trip: carryOnTrip, profile: profile)
        #expect(before.uncovered.isEmpty, "without the points both days are dressed: \(before.summary)")
        let result = PackingOptimizer(options: .carryOn).pack(closet: closet, trip: carryOnTrip, profile: profile)
        #expect(result.uncovered.isEmpty, "\(result.summary) \(result.items.map(\.id))")
        #expect(result.items.contains(slim))
    }

    /// A day dressed too cold counts as covered, so nothing would notice a coat chosen for the points at 5° leaving
    /// the 4° day in a colder one: the bag brings the warmer coat.
    @Test func theLayerPointsNeverPackTheColderCoat() {
        let tees = [makeItem("tee1", .top, ["#7E7C78"], warmth: 1), makeItem("tee2", .top, ["#7E7C78"], warmth: 1)]
        let layer = makeItem("layer", .midLayer, ["#B9D49C"], warmth: 3, fit: .oversized)
        let warmer = makeItem("b-coat", .outerwear, ["#EDCF73"], warmth: 2, fit: .regular)
        let colder = makeItem("a-coat", .outerwear, ["#EDCF73"], warmth: 1, fit: .oversized)
        let closet = tees + [layer, warmer, colder, jeans, sneakers]

        let before = PackingOptimizer(generator: withoutPoints, options: .carryOn).pack(
            closet: closet,
            trip: carryOnTrip
        )
        #expect(before.items.contains(warmer), "without the points the warmer coat goes: \(before.items.map(\.id))")
        let result = PackingOptimizer(options: .carryOn).pack(closet: closet, trip: carryOnTrip)
        #expect(result.items.contains(warmer), "\(result.summary) \(result.items.map(\.id))")
        #expect(!result.items.contains(colder))
    }

    /// What goes in the bag is chosen without the points, so it is what it was before them, while the days are
    /// dressed from it with them.
    @Test func theBagIsTheSameWithOrWithoutThePoints() {
        let closet = Fixtures.closet.map { item in
            guard item.category == .midLayer else { return item }
            var looser = item
            looser.fit = item.fit == .slim ? .regular : .relaxed
            return looser
        }
        // Two trips whose bag the points changed when they chose it.
        for trip in [
            Fixtures.days(3, weather: Weather(feelsLikeC: 0), occasions: [.casual]),
            Fixtures.days(3, weather: Weather(feelsLikeC: 5), occasions: [.work]),
        ] {
            let with = PackingOptimizer().pack(closet: closet, trip: trip)
            let without = PackingOptimizer(generator: withoutPoints).pack(closet: closet, trip: trip)

            #expect(with.items.map(\.id) == without.items.map(\.id))
            #expect(with.uncovered.count == without.uncovered.count && with.tooCold.count == without.tooCold.count)
        }
    }

    /// Among the outfits a bag makes for a day, the stack whose layer sits under the jacket is worn.
    @Test func aDayIsDressedInTheBetterFittingStack() throws {
        // Ties between outfits go to the lower id: the loose hoodie's.
        let loose = hoodie(.relaxed, id: "a-hoodie")
        let fitting = hoodie(.regular, id: "b-hoodie")
        let closet = [tee, loose, fitting, jacket(.regular), jeans, sneakers]
        var options = PackingOptions()
        options.mustPack = [loose.id, fitting.id]
        let trip = Fixtures.days(1, weather: Weather(feelsLikeC: 5), occasions: [.casual])

        let before = PackingOptimizer(generator: withoutPoints, options: options).pack(closet: closet, trip: trip)
        #expect(before.assignments.first?.outfit?.outfit.midLayer == loose, "without the points the tie goes by id")
        let result = PackingOptimizer(options: options).pack(closet: closet, trip: trip)
        let worn = try #require(result.assignments.first?.outfit)
        #expect(worn.outfit.midLayer == fitting, "\(worn.id)")
    }
}
