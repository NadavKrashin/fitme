import CoreGraphics
import FitEngine
import Foundation

/// The plain background a studio photo is drawn on, chosen so the piece can be cut out of it again: white for most
/// pieces, a mid gray for a white, cream or other light one, whose highlights would vanish into white.
enum StudioBackground: String, Sendable {
    case white
    case lightGray

    /// A color this light (OKLab lightness, sRGB 184 for a gray) covering this much of the piece would lose its
    /// highlights to white. 0.78, not 0.85: a cream jacket measured from its crop came out 0.815, and on white its
    /// highlights were cut away with the background.
    private static let lightestOnWhite = 0.78
    private static let significantShare = 0.15

    /// The color the proxy asks for, as drawn: the plain-background cutout looks for it.
    var color: CGColor {
        switch self {
        case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        // 128: the lightest piece drawn on it (OKLab lightness 0.78, sRGB 184 for a gray) stays 56 levels clear of it,
        // and 32 clear of the lightest gray the drawing check accepts (152), past the studio cutout's tolerance of 24,
        // so cutting it back out never erases it. A #BDBDBD gray once left a #D4D4D4 piece 23 apart.
        case .lightGray: CGColor(srgbRed: 128 / 255, green: 128 / 255, blue: 128 / 255, alpha: 1)
        }
    }

    /// The drawn background's median may be this far from the color asked for (largest channel difference, 0...255):
    /// a gray must be drawn between 104 and 152, and white no darker than 231. Separate from the cutout's own
    /// tolerance, though the same number: this only asks whether the model drew the background asked for. A gray
    /// drawn 24 levels light still leaves the lightest piece put on it (184) 32 levels clear.
    static let drawnTolerance = 24
    /// How far a border pixel may be from the drawn background's median and still be that background; and how much
    /// of the border must be. A border half white and half gray is no plain background.
    static let borderSpread = 24
    static let plainBorder = 0.9

    /// The gray level asked for (all three channels).
    var level: Int {
        switch self {
        case .white: 255
        case .lightGray: 128
        }
    }

    /// Whether a drawing's border is the plain background asked for.
    func isDrawn(on border: SubjectMask.Border) -> Bool {
        border.difference(fromGray: level) <= Self.drawnTolerance && border.agreement >= Self.plainBorder
    }

    /// - Parameter colors: The piece's measured colors.
    static func choose(for colors: [ItemColor]) -> StudioBackground {
        let isLight = colors.contains { $0.proportion >= significantShare && $0.lab.L >= lightestOnWhite }
        return isLight ? .lightGray : .white
    }
}

/// The colors of a studio drawing against its phone version's. The verdict on a drawing is Claude's (the proxy's judge,
/// `StudioVerdict`): a palette can't tell a faithful drawing from a wrong one when the phone version also holds the
/// wearer, the bed or a chair, and shading splits one color into several clusters. What's left here is the "added
/// colors" check, kept as a measurement: it's logged, never acted on, since it still compares against that
/// contaminated reference.
enum StudioFidelity {
    /// Clusters down to this share of the piece count: a logo or a trim.
    static let smallestCluster = 0.02
    static let paletteSize = 6
    /// A studio color this big must have been in the phone version.
    private static let mayNotAdd = 0.08
    /// The same color seen in the phone's light and in the studio's: lightness may move this much (wrinkles and
    /// shadow are gone in the studio photo)...
    private static let sameLightness = 0.18
    /// ...while the color itself (the a/b plane) may barely move.
    private static let sameHue = 0.05

    static func palette(of pixels: [RGB]) -> [ItemColor] {
        ColorExtractor.dominantColors(in: pixels, maxColors: paletteSize, minimumShare: smallestCluster)
    }

    /// Whether the studio photo has a color, big enough to matter, that the phone version doesn't.
    static func addsColor(phone: [ItemColor], studio: [ItemColor]) -> Bool {
        studio.contains { color in color.proportion >= mayNotAdd && !phone.contains { isSame($0, color) } }
    }

    private static func isSame(_ one: ItemColor, _ other: ItemColor) -> Bool {
        let hue = hypot(one.lab.a - other.lab.a, one.lab.b - other.lab.b)
        return abs(one.lab.L - other.lab.L) <= sameLightness && hue <= sameHue
    }
}
