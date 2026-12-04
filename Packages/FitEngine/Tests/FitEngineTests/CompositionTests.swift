import Testing
@testable import FitEngine

/// The rules the stylist chat checks its outfits against: true on any day and for any occasion.
struct CompositionTests {
    private let tote = makeItem("black tote", .bag, ["#1A1A1A"])
    private let crossbody = makeItem("tan crossbody", .bag, ["#B98A5A"])
    private let belt = makeItem("brown belt", .belt, ["#6B4226"])
    private let otherBelt = makeItem("black belt", .belt, ["#101010"])

    @Test func aCompleteOutfitHoldsTogether() {
        let outfit = Outfit(items: [Fixtures.item("t07"), Fixtures.item("b04"), Fixtures.item("s03"), tote, belt])
        #expect(Rules.compositionViolations(of: outfit).isEmpty)
        #expect(Rules.compositionViolations(of: Fixtures.outfit("d02", "m03", "s03")).isEmpty)
    }

    @Test func theShapeOfTheClothesIsChecked() {
        let needsTopAndBottom = Violation.structure("needs a top and bottom, or a one-piece")
        let needsShoes = Violation.structure("needs one pair of shoes")
        let tooManyLayers = Violation.structure("too many layers")

        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "s03")) == [needsTopAndBottom])
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "d02", "s03")) == [needsTopAndBottom])
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "b04")) == [needsShoes])
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "b04", "s03", "s01")) == [needsShoes])
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "m01", "m03", "b04", "s03")) == [tooManyLayers])
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "o03", "o07", "b04", "s03")) == [tooManyLayers])
    }

    @Test func oneExtraOfEachKind() {
        let clothes = [Fixtures.item("t07"), Fixtures.item("b04"), Fixtures.item("s03")]
        let oneOfEachKind = Violation.structure("one extra of each kind")

        #expect(Rules.compositionViolations(of: Outfit(items: clothes + [tote, crossbody])) == [oneOfEachKind])
        #expect(Rules.compositionViolations(of: Outfit(items: clothes + [belt, otherBelt, tote])) == [oneOfEachKind])
        #expect(Rules.compositionViolations(of: Outfit(items: clothes + [belt, tote])).isEmpty)
    }

    @Test func piecesThatDontGoTogether() {
        // A blazer with gym shorts.
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t07", "m05", "b11", "s01")) == [.formalityClash])
        // A sweater under a fleece.
        #expect(Rules.compositionViolations(of: Fixtures.outfit("t17", "m04", "b01", "s01")) == [.bulkyUnderLayer])
        // A denim jacket over a chambray shirt with light jeans.
        #expect(Rules.compositionViolations(of: Fixtures.outfit("o01", "t10", "b02", "s01")) == [.tooMuchDenim])
    }

    @Test func aSuitJacketOnlyGoesWithItsTrousers() {
        let shirt = makeItem("white shirt", .top, ["#FFFFFF"], formality: 5, warmth: 2)
        let jacket = makeItem("charcoal suit jacket", .midLayer, ["#36383C"], formality: 5, warmth: 2)
        let suitTrousers = makeItem("charcoal suit trousers", .bottom, ["#36383C"], formality: 5, warmth: 2)
        let greyTrousers = makeItem("grey wool trousers", .bottom, ["#8E8E8E"], formality: 4, warmth: 3)
        let shoes = makeItem("black oxfords", .shoes, ["#101010"], formality: 5, warmth: 2)

        #expect(Rules.compositionViolations(of: Outfit(items: [shirt, jacket, suitTrousers, shoes])).isEmpty)
        #expect(Rules.compositionViolations(of: Outfit(items: [shirt, jacket, greyTrousers, shoes])) == [.splitSuit])
    }

    /// A chat outfit may be for tomorrow's beach or next week's wedding: today's weather and occasion don't apply.
    @Test func theDayAndTheOccasionAreNotChecked() {
        let summer = Fixtures.outfit("t01", "b09", "s05")
        let cold = Fixtures.context(.casual, Weather(feelsLikeC: 2))
        #expect(Rules.violations(of: summer, context: cold).contains(.tooCold))
        #expect(Rules.compositionViolations(of: summer).isEmpty)

        let everyday = Fixtures.outfit("t01", "b01", "s01")
        #expect(Rules.violations(of: everyday, context: Fixtures.context(.formal)).contains(.occasionMismatch))
        #expect(Rules.compositionViolations(of: everyday).isEmpty)
    }

    /// The extras rule is the chat's: the generator never puts two bags on an outfit, and its rules stay as they were.
    @Test func violationsForADayStayAsTheyWere() {
        let clothes = Fixtures.outfit("t07", "b04", "s03")
        let twoBags = Outfit(items: clothes.items + [tote, crossbody])
        let context = Fixtures.context(.smartCasual)
        #expect(Rules.violations(of: twoBags, context: context) == Rules.violations(of: clothes, context: context))
        #expect(Rules.violations(of: Fixtures.outfit("t07", "m05", "b11", "s01"), context: context)
            .contains(.formalityClash))
    }
}
