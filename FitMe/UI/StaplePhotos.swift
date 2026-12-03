import Foundation

/// Photos of the wardrobe staples FitMe can suggest (`GapCatalog`), so a suggestion looks like the piece and not like
/// an icon. They show a kind of piece, not a product. Bundled in every build as `<item id>.png`.
enum StaplePhotos {
    static func cutout(for itemID: String, bundle: Bundle = .main) -> Data? {
        guard itemID.hasPrefix("gap-") else { return nil }
        return bundle.url(forResource: itemID, withExtension: "png").flatMap { try? Data(contentsOf: $0) }
    }
}
