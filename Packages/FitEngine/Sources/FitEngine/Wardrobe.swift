import Foundation

/// Whose clothes FitMe styles: the dress codes, the stylist's guidance and the staples it suggests depend on it.
/// Chosen by the person on Your style; not taste, so it never reorders outfits by itself.
public enum Wardrobe: String, Codable, CaseIterable, Sendable {
    case menswear, womenswear, both

    /// What FitMe styles for someone who hasn't chosen: menswear, which is all FitMe styled before the choice
    /// existed, so an install that never answered sees nothing change.
    public init(chosen: Wardrobe?) {
        self = chosen ?? .menswear
    }
}
