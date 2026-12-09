import FitEngine
import Testing
import UIKit
@testable import FitMe

/// Wording and glyphs on Insights and the closet's filters (from Nadav's beta, 2026-12-03).
@MainActor
struct InsightsDisplayTests {
    /// Only the first word of a color's name gets a capital: "Dark grey", not "Dark Grey".
    @Test func aLearnedPairingReadsAsASentence() {
        #expect(StyleView.pairingText(.charcoal, .grey) == "Dark grey with grey")
        #expect(StyleView.pairingText(.charcoal, .charcoal) == "Dark grey on dark grey")
        #expect(StyleView.pairingText(.denim, .brown) == "Denim blue with dark brown")
    }

    @Test func colorFilterChipsCapitalizeOnlyTheFirstWord() {
        #expect(ColorFamily.charcoal.title == "Dark grey")
        #expect(ColorFamily.denim.title == "Denim blue")
        #expect(ColorFamily.navy.title == "Navy")
    }

    /// A suggested piece is shown as clothing, not as an icon (Nadav, 2026-12-03): every staple FitMe can suggest,
    /// for any wardrobe, has a photo in the app, and nothing else borrows one.
    @Test func everyStapleFitMeCanSuggestHasAPhoto() {
        for wardrobe in Wardrobe.allCases {
            for staple in GapCatalog.staples(for: wardrobe) {
                let photo = StaplePhotos.cutout(for: staple.id, wardrobe: wardrobe).flatMap(UIImage.init(data:))
                #expect(photo != nil, "\(staple.id), \(wardrobe)")
            }
        }
        #expect(StaplePhotos.cutout(for: "t01", wardrobe: .womenswear) == nil)
    }

    /// Apple has no trousers symbol, and a blank rectangle read as a missing picture: bottoms are drawn instead.
    @Test func everyCategoryHasASymbolThatExistsOrADrawnGlyph() {
        #expect(ItemCategory.bottom.symbolName == nil, "bottoms take the drawn glyph")
        for category in ItemCategory.allCases where category != .bottom {
            let symbol = category.symbolName
            #expect(symbol.flatMap { UIImage(systemName: $0) } != nil, "\(category): \(symbol ?? "none")")
        }
    }
}
