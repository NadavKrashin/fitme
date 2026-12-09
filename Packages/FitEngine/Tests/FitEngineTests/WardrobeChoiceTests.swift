import Foundation
import Testing
@testable import FitEngine

/// Men's, women's or both, chosen on Your style. Not taste: it decides which dress codes outfits are judged by.
struct WardrobeChoiceTests {
    private func profile(_ wardrobe: FitEngine.Wardrobe?, loving colors: Set<ColorFamily> = []) -> StyleProfile {
        StyleProfile(preferences: StylePreferences(lovedColors: colors, wardrobe: wardrobe))
    }

    /// Every install from before the choice existed has preferences without it.
    @Test func preferencesSavedBeforeTheChoiceDecodeWithNone() throws {
        let saved = #"{"lovedColors":["navy"],"avoidedColors":[],"styles":["minimal"],"fit":"relaxed"}"#

        let preferences = try JSONDecoder().decode(StylePreferences.self, from: Data(saved.utf8))

        #expect(preferences.wardrobe == nil)
        #expect(preferences.lovedColors == [.navy])
        #expect(preferences.fit == .relaxed)
    }

    @Test func theChoiceSurvivesARoundTrip() throws {
        for wardrobe in FitEngine.Wardrobe.allCases {
            let preferences = StylePreferences(lovedColors: [.navy], wardrobe: wardrobe)
            let decoded = try JSONDecoder().decode(StylePreferences.self, from: JSONEncoder().encode(preferences))
            #expect(decoded == preferences)
            #expect(decoded.wardrobe == wardrobe)
        }
    }

    /// Never asked is menswear, which is what FitMe always was.
    @Test func noChoiceDressesAsMenswear() {
        let day = Fixtures.context(.formal)
        var stated = day
        stated.profile = profile(nil)
        var men = day
        men.profile = profile(.menswear)

        #expect(day.wardrobe == .menswear)
        #expect(stated.wardrobe == .menswear)
        #expect(men.wardrobe == .menswear)
        #expect(FitEngine.Wardrobe(chosen: nil) == .menswear)
        #expect(FitEngine.Wardrobe(chosen: .both) == .both)
    }

    @Test func theChoiceIsNotTaste() {
        let outfit = Fixtures.outfit("t05", "b04", "s01").items
        for wardrobe in FitEngine.Wardrobe.allCases {
            let preferences = StylePreferences(wardrobe: wardrobe)
            #expect(preferences.isEmpty)
            #expect(preferences.score(outfit) == StylePreferences().score(outfit))
        }
    }

    /// A search made without taste still dresses for the chosen wardrobe: Women's with a loved color.
    @Test func settingTasteAsideKeepsTheWardrobe() {
        var day = Fixtures.context(.formal)
        day.profile = profile(.womenswear, loving: [.navy])

        let plain = day.withoutStatedTaste

        #expect(plain.profile?.preferences.isEmpty == true)
        #expect(plain.profile?.preferences.wardrobe == .womenswear)
        #expect(plain.wardrobe == .womenswear)
        #expect(StylePreferences(lovedColors: [.navy], wardrobe: .both).withoutStatedTaste
            == StylePreferences(wardrobe: .both))
    }

    /// The bag is judged by the wardrobe in the profile, taste or not: a formal dinner with no jacket in the
    /// closet is dressed for womenswear and not for menswear.
    @Test func packingJudgesByTheWardrobe() {
        let closet = [WomensPieces.blouse, WomensPieces.trousers, WomensPieces.pumps]
        let trip = Fixtures.days(1, weather: Weather(feelsLikeC: 20), occasions: [.formal])

        let women = PackingOptimizer().pack(closet: closet, trip: trip, profile: profile(.womenswear, loving: [.red]))
        let men = PackingOptimizer().pack(closet: closet, trip: trip, profile: profile(.menswear, loving: [.red]))

        #expect(women.uncovered.isEmpty)
        #expect(men.uncovered.count == 1, "menswear formal wears a jacket")
    }

    /// Room for two pairs of shoes, a formal dinner with no jacket in the closet, and a workout. Avoiding black
    /// packs the loafers over the black pumps and leaves a day undressed, so the packer tries again without taste.
    /// That second try must still dress for women: judged as menswear, the jacketless dinner would count as
    /// undressed too and the bag that left a day bare would stand.
    @Test func packingAgainWithoutTasteStillDressesForWomen() {
        let closet = [
            WomensPieces.blouse,
            Self.piece("White tee", .top, "#F5F5F2", 2, 1, [.minimal]),
            Self.piece("Training tee", .top, "#8A8F96", 1, 1, [.sporty]),
            WomensPieces.trousers,
            Self.piece("Jeans", .bottom, "#2C3E5C", 2, 3),
            Self.piece("Running shorts", .bottom, "#1B1B1B", 1, 1, [.sporty]),
            WomensPieces.pumps,
            Self.piece("Running shoes", .shoes, "#8A8F96", 1, 2, [.sporty]),
            Self.piece("Brown loafers", .shoes, "#4A2E1F", 4, 2, [.classic]),
        ]
        let mild = Weather(feelsLikeC: 18)
        let trip = Fixtures.days(2, weather: mild, occasions: [.casual, .work])
            + Fixtures.days(1, weather: mild, occasions: [.formal], from: 2)
            + Fixtures.days(1, weather: mild, occasions: [.sport], from: 3)
        var options = PackingOptions()
        options.maxShoes = 2
        let avoidsBlack = StyleProfile(preferences: StylePreferences(avoidedColors: [.black], wardrobe: .womenswear))

        let packed = PackingOptimizer(options: options).pack(closet: closet, trip: trip, profile: avoidsBlack)

        #expect(packed.uncovered.isEmpty)
    }

    private static func piece(
        _ name: String,
        _ category: ItemCategory,
        _ hex: String,
        _ formality: Int,
        _ warmth: Int,
        _ tags: Set<StyleTag> = []
    ) -> Item {
        Item(
            id: name,
            name: name,
            category: category,
            colors: [ItemColor(hex: hex)],
            formality: formality,
            warmth: warmth,
            styleTags: tags
        )
    }
}

/// Plain women's pieces for rule tests, tagged as the tagging guidance would. Each one's name is its id.
enum WomensPieces {
    static let blouse = piece("Cream silk blouse", .top, "#EFE6D6", formality: 4, warmth: 2)
    static let trousers = piece("Black tailored trousers", .bottom, "#1A1A1C", formality: 4, warmth: 2)
    static let pumps = piece("Black heeled pumps", .shoes, "#101010", formality: 4, warmth: 2)
    static let tanPumps = piece("Tan heeled pumps", .shoes, "#B98B5E", formality: 4, warmth: 2)
    static let blazer = piece("Navy blazer", .midLayer, "#1F2B48", formality: 4, warmth: 2)

    static func piece(
        _ name: String,
        _ category: ItemCategory,
        _ hex: String,
        formality: Int,
        warmth: Int,
        subcategory: String? = nil
    ) -> Item {
        Item(
            id: name,
            name: name,
            category: category,
            subcategory: subcategory,
            colors: [ItemColor(hex: hex)],
            formality: formality,
            warmth: warmth
        )
    }
}
