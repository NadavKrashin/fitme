import FitEngine
import Testing
@testable import FitMe

/// What "Before you buy" says, from the engine's answer alone.
struct StoreCheckVerdictTests {
    private func owned(_ name: String) -> Item {
        Item(id: name, name: name, category: .top, colors: [ItemColor(hex: "#22304D")], formality: 3, warmth: 3)
    }

    private func verdict(
        isExtra: Bool = false,
        new: Int = 0,
        goesWith: Int = 0,
        closetLooks: Int = 100,
        pairsWith: Int = 0,
        rescues: Int = 0,
        similar: [String] = []
    ) -> StoreCheckVerdict {
        let partners = (0 ..< pairsWith).map { "p\($0)" }
        return StoreCheckVerdict(.judged(PurchaseFit(
            isExtra: isExtra,
            newOutfits: new,
            goesWith: goesWith,
            closetLooks: closetLooks,
            pairsWith: partners,
            rescues: Array(partners.prefix(rescues)),
            similar: similar.map(owned),
            examples: []
        )))
    }

    @Test func headlines() {
        #expect(verdict(new: 5, goesWith: 9).headline == "Adds a lot to your closet")
        #expect(verdict(new: 4, goesWith: 9).headline == "Adds a few new outfits")
        #expect(verdict(new: 1, goesWith: 1).headline == "Adds a few new outfits")
        #expect(verdict(goesWith: 6, similar: ["Navy crewneck sweater"]).headline == "You have one like it")
        // The engine counts looks, not variety: it can't say a new overshirt adds nothing.
        #expect(verdict(goesWith: 6).headline == "Goes with what you have")
        #expect(verdict().headline == "Hard to wear with your closet")
        #expect(StoreCheckVerdict(.unstyled).headline == "FitMe doesn't style this kind of piece yet.")
    }

    /// An extra's headline is a share of the closet's looks: "772 of your outfits" said nothing.
    @Test func anExtraGoesWithAShareOfTheOutfits() {
        let headline = { (part: Int, whole: Int) in
            verdict(isExtra: true, goesWith: part, closetLooks: whole).headline
        }
        #expect(headline(772, 883) == "Goes with most of your outfits")
        #expect(headline(2, 3) == "Goes with most of your outfits")
        #expect(headline(66, 100) == "Goes with about half of your outfits")
        #expect(headline(1, 3) == "Goes with about half of your outfits")
        #expect(headline(32, 100) == "Goes with a few of your outfits")
        #expect(headline(1, 883) == "Goes with a few of your outfits")
        #expect(headline(0, 883) == "Doesn't go with your outfits")
        #expect(headline(0, 0) == "Doesn't go with your outfits")
    }

    /// A closet that can't make an outfit says what it lacks: a dress and no shoes needs only shoes.
    @Test func aClosetTooThinSaysWhatToAdd() {
        let headline = { (missing: [ItemCategory]) in StoreCheckVerdict(.closetTooThin(missing: missing)).headline }
        #expect(headline([.shoes]) == "Add shoes first: FitMe needs them to put an outfit together.")
        #expect(headline([.top]) == "Add a top first: FitMe needs one to put an outfit together.")
        #expect(headline([.bottom]) == "Add bottoms first: FitMe needs them to put an outfit together.")
        #expect(headline([.top, .bottom]) == "Add a few more pieces first: FitMe needs tops and bottoms to judge.")
        #expect(headline([.bottom, .shoes]) == "Add a few more pieces first: FitMe needs bottoms and shoes to judge.")
        #expect(headline([.top, .bottom, .shoes])
            == "Add a few more pieces first: FitMe needs tops, bottoms and shoes to judge.")
        #expect(StoreCheckVerdict(.closetTooThin(missing: [.shoes])).lines.isEmpty)
    }

    /// New outfits win over a piece like it: a copy that still makes new outfits is worth knowing about.
    @Test func newOutfitsComeBeforeOneLikeIt() {
        #expect(verdict(new: 2, goesWith: 6, similar: ["Navy crewneck sweater"]).headline == "Adds a few new outfits")
    }

    @Test func eachLineOnlyWhenItApplies() {
        #expect(verdict(goesWith: 3).lines.isEmpty)
        #expect(verdict().lines.isEmpty)
        #expect(StoreCheckVerdict(.unstyled).lines.isEmpty)
    }

    /// The count says "unlocks", as Insights' best next buy does.
    @Test func newOutfitsLine() {
        #expect(verdict(new: 12, goesWith: 4).lines == ["Unlocks 12 new outfits"])
        #expect(verdict(new: 1, goesWith: 1).lines == ["Unlocks 1 new outfit"])
    }

    @Test func goesWithLine() {
        #expect(verdict(goesWith: 4, pairsWith: 7).lines == ["Goes with 7 of your pieces"])
    }

    @Test func likeYourLineNamesUpToTwo() {
        #expect(verdict(goesWith: 1, similar: ["Navy crewneck sweater"]).lines == ["Like your navy crewneck sweater"])
        #expect(verdict(goesWith: 1, similar: ["Navy crewneck sweater", "Navy merino sweater", "Navy hoodie"]).lines
            == ["Like your navy crewneck sweater and navy merino sweater"])
    }

    @Test func hardToStyleLine() {
        #expect(verdict(goesWith: 2, pairsWith: 3, rescues: 2).lines
            == ["Goes with 3 of your pieces", "Gives outfits to 2 pieces that are hard to style"])
        #expect(verdict(goesWith: 2, pairsWith: 3, rescues: 1).lines.last
            == "Gives outfits to 1 piece that's hard to style")
    }

    @Test func allTheLinesInOrder() {
        #expect(verdict(new: 6, goesWith: 8, pairsWith: 5, rescues: 1, similar: ["Grey tee"]).lines == [
            "Unlocks 6 new outfits",
            "Goes with 5 of your pieces",
            "Like your grey tee",
            "Gives outfits to 1 piece that's hard to style",
        ])
    }

    @Test func anExtrasLines() {
        let tote = verdict(isExtra: true, goesWith: 20, pairsWith: 12, rescues: 2, similar: ["Navy canvas tote"])
        #expect(tote.headline == "Goes with a few of your outfits")
        // No hard-to-style line: an extra finishes outfits, it gives none.
        #expect(tote.lines == ["Goes with 12 of your pieces", "Like your navy canvas tote"])
    }

    @Test func whatFitMeReadIsTheNameAndTheKindOfPiece() {
        let overshirt = Item(
            id: "o",
            name: "Navy wool overshirt",
            category: .midLayer,
            colors: [],
            formality: 3,
            warmth: 3
        )
        var unnamed = overshirt
        unnamed.name = " "
        #expect(StoreCheckResultView.readAs(overshirt) == "Navy wool overshirt · Layer over the top")
        #expect(StoreCheckResultView.readAs(unnamed) == "Layer over the top")
    }

    @Test func whatBoughtItSays() {
        #expect(StoreCheckResultView.note(.added, isNamed: true) == "Added to your closet")
        #expect(StoreCheckResultView.note(.alreadyKept(.closet(itemID: "t1")), isNamed: true)
            == "It's already in your closet.")
        #expect(StoreCheckResultView.note(.alreadyKept(.inbox), isNamed: true)
            == "It's already in your inbox, waiting to be added.")
        #expect(StoreCheckResultView.note(.failed, isNamed: true)?.hasPrefix("Couldn't add it") == true)
        #expect(StoreCheckResultView.note(.notYet, isNamed: true) == nil)
        #expect(StoreCheckResultView.note(.notYet, isNamed: false)?.contains("name") == true)
    }

    /// While a trip is on, the note says whether the piece went in its bag too.
    @Test func whatBoughtItSaysWhileATripIsOn() {
        let bag = { (state: StoreCheckModel.BagAdd) in (name: "your bag", state: state) }
        #expect(StoreCheckResultView.note(.added, isNamed: true, bag: bag(.added))
            == "Added to your closet and your bag")
        #expect(StoreCheckResultView.note(.added, isNamed: true, bag: (name: "your Lisbon bag", state: .notYet))
            == "Added to your closet")
        #expect(StoreCheckResultView.note(.added, isNamed: true, bag: bag(.failed))?
            .contains("Couldn't add it to your bag") == true)
        #expect(StoreCheckResultView.note(.alreadyKept(.closet(itemID: "t1")), isNamed: true, bag: bag(.added))
            == "It's already in your closet. Added to your bag.")
        #expect(StoreCheckResultView.note(.alreadyKept(.inbox), isNamed: true, bag: bag(.notYet))
            == "It's already in your inbox. Add it to your closet from there first, then to your bag.")
    }
}
