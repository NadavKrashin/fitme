import FitEngine
import Foundation

/// Photos of the wardrobe staples FitMe can suggest (`GapCatalog`), so a suggestion looks like the piece and not like
/// an icon. They show a kind of piece, not a product. Bundled in every build as `<item id>.png`. A staple both
/// wardrobes share can also have a women's cut, `<item id>-women.png`: a women's closet offered a white oxford shirt
/// was shown the men's one. A closet with both keeps the plain photo, which is the one it had before the choice.
enum StaplePhotos {
    static func cutout(for itemID: String, wardrobe: Wardrobe, bundle: Bundle = .main) -> Data? {
        guard itemID.hasPrefix("gap-") else { return nil }
        if wardrobe == .womenswear, let womens = photo(named: "\(itemID)-women", in: bundle) {
            return womens
        }
        return photo(named: itemID, in: bundle)
    }

    /// Nil when the bundle has no such photo: the staple is then drawn as a swatch.
    private static func photo(named name: String, in bundle: Bundle) -> Data? {
        bundle.url(forResource: name, withExtension: "png").flatMap { try? Data(contentsOf: $0) }
    }
}
