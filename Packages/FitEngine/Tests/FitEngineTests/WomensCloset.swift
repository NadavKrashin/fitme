import Foundation
@testable import FitEngine

/// A women's closet of about 25 pieces, tagged as the tagging guidance says: day and evening dresses, skirts,
/// blouses, tees, knits, jeans, tailored trousers, heels, flats, sandals, ankle boots, sneakers and the layers. Each
/// piece's name is its id, and says what it is (a skirt is read as one by its name).
enum WomensCloset {
    static let items: [Item] = [
        // Tops
        piece("White cotton tee", .top, ["#F5F5F2"], 2, 1, styles: [.minimal], fabric: .cotton),
        piece("Black tank top", .top, ["#161616"], 2, 1, styles: [.minimal], fabric: .cotton),
        piece(
            "Navy striped top",
            .top,
            ["#F3F0E8", "#1F2A44"],
            2,
            2,
            pattern: .stripe,
            styles: [.classic],
            fabric: .cotton
        ),
        piece("Cream silk blouse", .top, ["#EFE6D6"], 4, 2, styles: [.classic], fabric: .silk),
        piece("White cotton blouse", .top, ["#F7F7F5"], 3, 2, styles: [.classic], fabric: .cotton),
        piece("Black fine-knit sweater", .top, ["#1B1B1D"], 3, 3, styles: [.minimal], fabric: .wool),
        piece("Grey merino sweater", .top, ["#8A8D91"], 3, 3, styles: [.classic], fabric: .wool),
        // Bottoms
        piece("Dark blue jeans", .bottom, ["#2C3E5C"], 2, 3, fit: .slim, fabric: .denim),
        piece("Black tailored trousers", .bottom, ["#1A1A1C"], 4, 2, fit: .slim, styles: [.classic], fabric: .wool),
        piece("Camel wide-leg trousers", .bottom, ["#B88F62"], 3, 2, fit: .relaxed, styles: [.classic]),
        piece("Black pleated midi skirt", .bottom, ["#18181A"], 3, 2, fit: .relaxed, styles: [.classic]),
        piece(
            "Floral mini skirt",
            .bottom,
            ["#E8D9C4", "#C0504D"],
            2,
            1,
            pattern: .floral,
            styles: [.romantic],
            fabric: .cotton
        ),
        piece("Grey wool pencil skirt", .bottom, ["#6E6E70"], 3, 3, fit: .slim, styles: [.classic], fabric: .wool),
        // Dresses
        piece(
            "Blue floral sundress",
            .onePiece,
            ["#A9C4E0", "#F5F5F2"],
            2,
            1,
            pattern: .floral,
            fit: .relaxed,
            styles: [.romantic],
            fabric: .cotton
        ),
        piece("Navy wrap dress", .onePiece, ["#26324E"], 3, 2, styles: [.classic]),
        piece("Black cocktail dress", .onePiece, ["#121212"], 4, 2, fit: .slim, styles: [.classic], fabric: .silk),
        piece("Grey knit dress", .onePiece, ["#7D7E80"], 3, 3, styles: [.minimal], fabric: .wool),
        // Shoes
        piece("White leather sneakers", .shoes, ["#F4F4F2"], 2, 2, styles: [.minimal], fabric: .leather),
        piece("Black ballet flats", .shoes, ["#151515"], 3, 2, styles: [.classic], fabric: .leather),
        piece("Black heeled pumps", .shoes, ["#101010"], 4, 2, styles: [.classic], fabric: .leather),
        piece("Tan strappy sandals", .shoes, ["#B98B5E"], 2, 1, fabric: .leather),
        piece(
            "Black leather ankle boots",
            .shoes,
            ["#1A1A1A"],
            3,
            4,
            styles: [.classic],
            waterResistant: true,
            fabric: .leather
        ),
        // Layers
        piece("Grey cardigan", .midLayer, ["#8C8C8E"], 3, 2, styles: [.classic], fabric: .wool),
        piece("Black blazer", .midLayer, ["#1C1C1E"], 4, 2, styles: [.classic], fabric: .wool),
        piece("Beige trench coat", .outerwear, ["#C9B28E"], 3, 3, styles: [.classic], fabric: .cotton),
        piece("Camel wool coat", .outerwear, ["#C19A6B"], 4, 5, styles: [.classic], fabric: .wool),
        piece(
            "Navy rain jacket",
            .outerwear,
            ["#1F2B48"],
            2,
            2,
            styles: [.outdoor],
            waterResistant: true,
            fabric: .technical
        ),
    ]

    private static func piece(
        _ name: String,
        _ category: ItemCategory,
        _ hexes: [String],
        _ formality: Int,
        _ warmth: Int,
        pattern: ItemPattern = .solid,
        fit: Fit = .regular,
        styles: Set<StyleTag> = [],
        waterResistant: Bool = false,
        fabric: Fabric? = nil
    ) -> Item {
        let shares = hexes.count == 1 ? [1.0] : [0.7, 0.3]
        return Item(
            id: name,
            name: name,
            category: category,
            colors: zip(hexes, shares).map { ItemColor(hex: $0, proportion: $1) },
            pattern: pattern,
            formality: formality,
            warmth: warmth,
            fit: fit,
            styleTags: styles,
            waterResistant: waterResistant,
            fabric: fabric
        )
    }
}
