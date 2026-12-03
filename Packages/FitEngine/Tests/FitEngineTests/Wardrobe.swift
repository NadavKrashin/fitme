import Foundation
@testable import FitEngine

/// The clothes and extras these tests dress: plain pieces, so each test changes one thing.
enum Wardrobe {
    static let brown = "#5C3B26"
    static let black = "#1A1A1A"
    static let navy = "#1F2A44"
    static let white = "#F5F5F2"
    static let beige = "#E3D5BC"
    static let grey = "#9A9A9A"
    static let red = "#B83A32"
    static let green = "#3F7A52"

    /// A white shirt, navy chinos and leather shoes, all at one formality.
    static func clothes(shoes: String = brown, formality: Int = 2) -> Outfit {
        Outfit(items: [
            makeItem("top", .top, [white], formality: formality, warmth: 2),
            makeItem("bottom", .bottom, [navy], formality: formality, warmth: 2),
            makeItem("shoes", .shoes, [shoes], formality: formality, warmth: 2),
        ])
    }

    static func extra(
        _ id: String,
        _ category: ItemCategory,
        _ hex: String = beige,
        formality: Int = 2,
        warmth: Int = 1,
        pattern: ItemPattern = .solid,
        statement: Bool = false,
        styles: Set<StyleTag> = []
    ) -> Item {
        var item = makeItem(id, category, [hex], pattern: pattern, formality: formality, warmth: warmth)
        item.isStatement = statement
        item.styleTags = styles
        return item
    }

    static func day(_ occasion: Occasion, _ feelsLikeC: Double = 20, rain: Double = 0) -> OutfitContext {
        Fixtures.context(occasion, Weather(feelsLikeC: feelsLikeC, precipitationChance: rain))
    }
}
