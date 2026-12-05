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

/// Whether a studio photo still shows the same piece. The redraw lays a crumpled or folded piece out flat, so its
/// outline may change; its colors may not. Every color of the phone version, down to a small logo or a thin stripe,
/// must be in the studio photo, the studio photo may add none, and the main colors keep their rough shares (navy and
/// white stripes stay about as wide). Both are compared after the phone's white balance, in OKLab.
enum StudioFidelity {
    /// Clusters down to this share of the piece count: a logo or a trim.
    static let smallestCluster = 0.02
    static let paletteSize = 6
    /// A phone color this big must be in the studio photo; smaller ones are noise.
    private static let mustKeep = 0.03
    /// A studio color this big must have been in the phone version.
    private static let mayNotAdd = 0.08
    /// Main colors, whose share is compared.
    private static let mainColor = 0.15
    private static let shareChange = 0.2
    /// The same color seen in the phone's light and in the studio's: lightness may move this much (wrinkles and
    /// shadow are gone in the studio photo)...
    private static let sameLightness = 0.18
    /// ...while the color itself (the a/b plane) may barely move.
    private static let sameHue = 0.05

    static func palette(of pixels: [RGB]) -> [ItemColor] {
        ColorExtractor.dominantColors(in: pixels, maxColors: paletteSize, minimumShare: smallestCluster)
    }

    /// Nil when the studio photo keeps the piece's colors; otherwise what changed, for the log (never the colors).
    ///
    /// Each color is compared with the colors nearest it, never through a chain of in-between shades (a dark gray
    /// redrawn as light gray mustn't pass by way of a mid gray), and each studio color's share counts once, for the
    /// phone color it's nearest (two close grays mustn't each claim the other's share).
    /// - Parameter phoneIsCutOut: False when the phone's version is the photo cropped to the piece, with what it lies
    ///   on around it (a cream jacket on a white sheet): then its colors include the sheet's, and only "nothing was
    ///   added" can be checked.
    static func problem(phone: [ItemColor], studio: [ItemColor], phoneIsCutOut: Bool = true) -> String? {
        guard !studio.isEmpty else { return "no piece in the studio photo" }
        if studio.contains(where: { color in color.proportion >= mayNotAdd && !phone.contains { isSame($0, color) } }) {
            return "a color was added"
        }
        guard phoneIsCutOut else { return nil }
        if phone.contains(where: { color in color.proportion >= mustKeep && !studio.contains { isSame($0, color) } }) {
            return "a color of the piece is missing"
        }
        // Every studio color big enough to matter already matched a phone color ("added" above); the phone's main
        // colors must keep their shares, counting each studio shade once, for the phone color it's nearest.
        let studioShares = shares(of: studio, givenTo: phone)
        let changed = phone.indices.contains {
            phone[$0].proportion >= mainColor && abs(studioShares[$0] - phone[$0].proportion) > shareChange
        }
        return changed ? "a main color's share changed" : nil
    }

    /// For each of `targets`, the share of `colors` nearest it among the targets they're the same color as. Each
    /// color's share goes to one target only.
    private static func shares(of colors: [ItemColor], givenTo targets: [ItemColor]) -> [Double] {
        var shares = [Double](repeating: 0, count: targets.count)
        for color in colors {
            let nearest = targets.indices.filter { isSame(targets[$0], color) }
                .min { targets[$0].lab.distance(to: color.lab) < targets[$1].lab.distance(to: color.lab) }
            if let nearest {
                shares[nearest] += color.proportion
            }
        }
        return shares
    }

    private static func isSame(_ one: ItemColor, _ other: ItemColor) -> Bool {
        let hue = hypot(one.lab.a - other.lab.a, one.lab.b - other.lab.b)
        return abs(one.lab.L - other.lab.L) <= sameLightness && hue <= sameHue
    }
}
