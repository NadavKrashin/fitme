import Testing
@testable import FitEngine

struct AnalyzerTests {
    let analyzer = ClosetAnalyzer()
    let tee = makeItem("tee", .top, ["#F5F5F2"])
    let shirt = makeItem("shirt", .top, ["#A9C4E0"], formality: 3, warmth: 2)
    let chinos = makeItem("chinos", .bottom, ["#27324A"], formality: 2, warmth: 2)
    let sneakers = makeItem("sneakers", .shoes, ["#F4F4F2"], warmth: 2)

    @Test func aPieceThatClashesWithEverythingIsHardToStyle() {
        let sequins = makeItem("sequins", .top, ["#C2463E"], pattern: .graphic, formality: 5, warmth: 2)
        let insights = analyzer.analyze([tee, shirt, chinos, sneakers, sequins], candidates: [])

        #expect(insights.looksByItem["sequins"] == 0)
        #expect(insights.hardToStyle.first == "sequins")
        #expect((insights.looksByItem["chinos"] ?? 0) > (insights.looksByItem["sequins"] ?? 0))
    }

    @Test func withoutShoesTheBestGapIsShoes() throws {
        let insights = analyzer.analyze([tee, shirt, chinos])

        let best = try #require(insights.gaps.first)
        #expect(best.item.category == .shoes)
        #expect(Set(best.rescues) == ["tee", "shirt", "chinos"])
        #expect(best.newOutfits > 0)
    }

    /// A suggestion comes with a few of the outfits it would make, so "unlocks 12 outfits" can be shown, not just
    /// claimed: each wears the new piece, is a good outfit for its kind of day, and is a different look.
    @Test func aGapComesWithExampleOutfits() throws {
        let best = try #require(analyzer.analyze([tee, shirt, chinos]).gaps.first)

        #expect(!best.examples.isEmpty)
        #expect(best.examples.count <= ClosetAnalyzer.exampleLimit)
        #expect(Set(best.examples.map { ClosetAnalyzer.lookKey($0.outfit) }).count == best.examples.count)
        for example in best.examples {
            #expect(example.outfit.contains(best.item))
            #expect(Rules.isValid(example.outfit, context: example.context), "\(example.outfit.id)")
            #expect(example.outfit.items.filter { $0 != best.item }.allSatisfy { best.pairsWith.contains($0.id) })
        }
    }

    /// Examples spread over kinds of day before they repeat one: the tee and the shirt, not the tee twice.
    @Test func examplesShowDifferentKindsOfDayFirst() throws {
        let best = try #require(analyzer.analyze([tee, shirt, chinos]).gaps.first)
        let occasions = best.examples.map(\.context.occasion)

        #expect(best.examples.count >= 2)
        #expect(Set(occasions.prefix(2)).count == 2, "\(occasions)")
    }

    /// Typical days are four temperatures for each occasion in turn: casual is 0...3, smart casual 4...7.
    private func look(_ top: String) -> Outfit {
        Outfit(items: [makeItem(top, .top, ["#F5F5F2"]), chinos, sneakers])
    }

    /// The same look is the best on a casual day and the only one for smart casual: it is shown for smart casual, so
    /// casual can show another look and two occasions appear, not casual twice (Codex review, 2026-12-03).
    @Test func examplesGiveALookToTheOccasionWithFewestChoices() {
        let examples = ClosetAnalyzer.examples(from: [0: look("a"), 1: look("b"), 4: look("a")])

        #expect(examples.map(\.context.occasion) == [.casual, .smartCasual])
        #expect(examples.map { $0.outfit.top?.id } == ["b", "a"])
        #expect(examples.map(\.context.weather.feelsLikeC) == [20, 28])
    }

    /// Three occasions, each of which can get its own look only if casual gives up its best one, and smart casual
    /// then gives up its second: all three are shown (Codex review, 2026-12-03).
    @Test func examplesCoverAsManyOccasionsAsTheLooksAllow() {
        let examples = ClosetAnalyzer.examples(from: [
            0: look("a"), 1: look("b"), 4: look("a"), 5: look("c"), 8: look("c"),
        ])

        #expect(examples.map(\.context.occasion) == [.casual, .smartCasual, .formal])
        #expect(examples.map { $0.outfit.top?.id } == ["b", "a", "c"])
    }

    /// With more looks than occasions, the rest are filled from the days left, in order, up to three; no look twice.
    @Test func examplesFillUpFromOtherDaysAndStopAtThree() {
        let examples = ClosetAnalyzer.examples(from: [
            0: look("a"), 1: look("b"), 2: look("a"), 3: look("c"), 4: look("d"), 5: look("e"),
        ])

        #expect(examples.map { $0.outfit.top?.id } == ["a", "b", "d"])
        #expect(examples.map(\.context.occasion) == [.casual, .casual, .smartCasual])
    }

    @Test func stapleAlreadyOwnedIsNotSuggested() {
        let insights = analyzer.analyze([tee, shirt, chinos, sneakers])
        #expect(!insights.gaps.contains { $0.item.id == "gap-white-sneakers" })
    }

    /// A coat is worth what it adds: plenty in a closet with no coat, little next to one that does the same job.
    @Test func aCoatCountsForTheColdDaysItOpensUp() throws {
        let camel = makeItem("camel coat", .outerwear, ["#C19A6B"], formality: 3, warmth: 5)
        let charcoal = makeItem("charcoal coat", .outerwear, ["#3A3A3C"], formality: 3, warmth: 5)
        let jumper = makeItem("jumper", .top, ["#8A8D91"], formality: 2, warmth: 3)
        let base = [tee, shirt, jumper, chinos, sneakers]

        let coatless = try #require(analyzer.analyze(base, candidates: [camel]).gaps.first)
        let alongside = analyzer.analyze(base + [charcoal], candidates: [camel]).gaps.first

        #expect(coatless.newOutfits > alongside?.newOutfits ?? 0)
    }

    /// A look is the base and shoes; the coat over it on a cold day doesn't make it a different look.
    @Test func layersDontMakeANewLook() {
        let coat = makeItem("coat", .outerwear, ["#3A3A3C"], warmth: 5)
        #expect(
            ClosetAnalyzer.lookKey(Outfit(items: [tee, chinos, sneakers, coat]))
                == ClosetAnalyzer.lookKey(Outfit(items: [tee, chinos, sneakers]))
        )
    }

    @Test func aPieceInTheWashStillCounts() {
        var washing = chinos
        washing.isAvailable = false
        let insights = analyzer.analyze([tee, shirt, washing, sneakers], candidates: [])
        #expect((insights.looksByItem["chinos"] ?? 0) > 0)
    }

    @Test func workhorsesAreThePiecesInTheMostLooks() throws {
        let insights = analyzer.analyze(Fixtures.closet, candidates: [])
        let top = try #require(insights.workhorses(limit: 1).first)
        #expect(insights.looksByItem.values.allSatisfy { $0 <= insights.looksByItem[top] ?? 0 })
        #expect(insights.totalLooks >= insights.looksByItem[top] ?? 0)
    }
}
