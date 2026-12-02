import Testing
@testable import FitEngine

/// Denim with denim, after menswear guides: two pieces in clearly different washes, never three. Found by probing the
/// demo closet (2026-12-02): a denim jacket over a chambray shirt with light jeans scored 100, and so did a chambray
/// shirt with light jeans in nearly the same blue.
struct DenimTests {
    private let cool = Fixtures.context(.casual, Weather(feelsLikeC: 12))

    private func denim(_ id: String, _ category: ItemCategory, _ hex: String, warmth: Int = 2) -> Item {
        var item = makeItem(id, category, [hex], warmth: warmth)
        item.fabric = .denim
        return item
    }

    private var jacket: Item {
        denim("denim jacket", .outerwear, "#4F6E92", warmth: 3)
    }

    private var lightJeans: Item {
        denim("light jeans", .bottom, "#8FA9C7")
    }

    private var darkJeans: Item {
        denim("dark jeans", .bottom, "#2C3E5C")
    }

    /// Chambray is cotton, but it reads as denim.
    private let chambray = makeItem("chambray shirt", .top, ["#6F8FAF"], warmth: 2)
    private let whiteTee = makeItem("white tee", .top, ["#F5F5F2"], warmth: 2)
    private let sneakers = makeItem("white sneakers", .shoes, ["#F2F2F0"], warmth: 2)

    @Test func chambrayAndLightWashReadAsDenimButDarkIndigoCottonDoesNot() {
        #expect(chambray.readsAsDenim)
        #expect(lightJeans.readsAsDenim)
        #expect(!makeItem("navy chinos", .bottom, ["#27324A"]).readsAsDenim)
        #expect(!makeItem("light blue oxford", .top, ["#C5D6EA"]).readsAsDenim)
    }

    @Test func threeDenimPiecesAreNeverAnOutfit() {
        let outfit = Outfit(items: [jacket, chambray, lightJeans, sneakers])
        #expect(Rules.violations(of: outfit, context: cool).contains(.tooMuchDenim))
        let two = Outfit(items: [jacket, whiteTee, lightJeans, sneakers])
        #expect(!Rules.violations(of: two, context: cool).contains(.tooMuchDenim))
    }

    /// A chambray shirt over light jeans is one blue head to toe; over dark indigo it's the classic contrast.
    @Test func matchingWashesScoreBelowContrastingOnes() {
        let matching = Outfit(items: [chambray, lightJeans, sneakers])
        let contrasting = Outfit(items: [chambray, darkJeans, sneakers])
        let matchingColor = OutfitScorer.colorHarmony(matching)
        let contrastingColor = OutfitScorer.colorHarmony(contrasting)

        #expect(matchingColor < 0.8, "\(matchingColor)")
        #expect(contrastingColor >= 0.9, "\(contrastingColor)")
    }

    /// A denim jacket over a tee with jeans of a clearly lighter wash is fine.
    @Test func aDenimJacketWithADifferentWashIsFine() {
        let outfit = Outfit(items: [jacket, whiteTee, lightJeans, sneakers])
        #expect(OutfitScorer.colorHarmony(outfit) >= 0.9)
    }
}
