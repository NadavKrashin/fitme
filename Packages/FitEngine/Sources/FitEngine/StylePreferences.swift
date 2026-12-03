import Foundation

/// What someone thinks of a color, as they told FitMe.
public enum ColorOpinion: String, CaseIterable, Sendable {
    case loved, fine, avoided
}

/// Taste the user stated themselves (Your style), as opposed to what FitMe learned from their reactions: colors they
/// love or avoid, and the styles they lean to. It reorders outfits and never removes one: a small closet must still
/// dress every day. Colors are the main color of each piece of clothing and of the shoes.
public struct StylePreferences: Codable, Equatable, Sendable {
    public private(set) var lovedColors: Set<ColorFamily>
    public private(set) var avoidedColors: Set<ColorFamily>
    public private(set) var styles: Set<StyleTag>

    /// Holds what `set` and `toggle` hold, also for preferences built or decoded whole: a color given as both loved
    /// and avoided is loved (what its chip shows), and styles beyond `maxStyles` are dropped, last in `styleChoices`
    /// first.
    public init(
        lovedColors: Set<ColorFamily> = [],
        avoidedColors: Set<ColorFamily> = [],
        styles: Set<StyleTag> = []
    ) {
        self.lovedColors = lovedColors
        self.avoidedColors = avoidedColors.subtracting(lovedColors)
        self.styles = Set(Self.styleChoices.filter(styles.contains).prefix(Self.maxStyles))
    }

    /// Preferences saved by another version may lack a field.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            lovedColors: c.decodeIfPresent(Set<ColorFamily>.self, forKey: .lovedColors) ?? [],
            avoidedColors: c.decodeIfPresent(Set<ColorFamily>.self, forKey: .avoidedColors) ?? [],
            styles: c.decodeIfPresent(Set<StyleTag>.self, forKey: .styles) ?? []
        )
    }

    /// More than a few styles is no preference at all.
    public static let maxStyles = 3
    /// The styles someone can lean to. Swimwear is a use, not a taste.
    public static let styleChoices: [StyleTag] = StyleTag.allCases.filter { $0 != .swim }

    /// Adds the style, or removes it if chosen; a style beyond `maxStyles`, or one that isn't a choice, isn't added.
    public mutating func toggle(_ style: StyleTag) {
        if styles.contains(style) {
            styles.remove(style)
        } else if styles.count < Self.maxStyles, Self.styleChoices.contains(style) {
            styles.insert(style)
        }
    }

    public var isEmpty: Bool {
        lovedColors.isEmpty && avoidedColors.isEmpty && styles.isEmpty
    }

    public func opinion(of color: ColorFamily) -> ColorOpinion {
        lovedColors.contains(color) ? .loved : (avoidedColors.contains(color) ? .avoided : .fine)
    }

    /// A color is loved, avoided or neither, never two at once.
    public mutating func set(_ opinion: ColorOpinion, for color: ColorFamily) {
        lovedColors.remove(color)
        avoidedColors.remove(color)
        switch opinion {
        case .loved: lovedColors.insert(color)
        case .avoided: avoidedColors.insert(color)
        case .fine: break
        }
    }

    // MARK: Scoring

    /// How much each part can move the ranking, as shares of `ScoreWeights.statedPoints`. Each has its own share,
    /// so choosing styles doesn't weaken what was said about colors.
    static let colorShare = 0.7
    static let styleShare = 0.3
    /// An outfit all in loved colors earns this much of the color share; one avoided piece that shows can cost all
    /// of it. "Not this" is the stronger statement.
    static let lovedCredit = 0.5

    /// How well an outfit's clothes suit the stated taste: 0...1, where 0.5 is "no opinion" (and what an empty
    /// preference always gives).
    public func score(_ clothes: [Item]) -> Double {
        let signal = Self.colorShare * colorSignal(clothes) + Self.styleShare * styleSignal(clothes)
        return 0.5 + 0.5 * min(1, max(-1, signal))
    }

    /// Loved colors by how much of the outfit they are; an avoided color by its most visible piece, so a coat or
    /// shoes in other colors don't dilute an avoided shirt away.
    private func colorSignal(_ clothes: [Item]) -> Double {
        var (loved, all, avoided) = (0.0, 0.0, 0.0)
        for piece in clothes {
            guard let family = piece.primaryColor?.family else { continue }
            let weight = Self.prominence(of: piece.category)
            all += weight
            if lovedColors.contains(family) {
                loved += weight
            }
            if avoidedColors.contains(family) {
                avoided = max(avoided, weight)
            }
        }
        guard all > 0 else { return 0 }
        return Self.lovedCredit * loved / all - avoided
    }

    /// How much a piece's color shows in the outfit: what covers the body most, least for the shoes.
    static func prominence(of category: ItemCategory) -> Double {
        switch category {
        case .top, .onePiece, .outerwear: 1
        case .bottom: 0.8
        case .midLayer: 0.7
        case .shoes: 0.4
        case .bag, .hat, .scarf, .belt, .watch, .jewelry, .accessory: 0
        }
    }

    /// The share of the tagged pieces that carry a chosen style. Other styles take nothing away, and untagged
    /// pieces say nothing.
    private func styleSignal(_ clothes: [Item]) -> Double {
        let tagged = clothes.map(\.styleTags).filter { !$0.isEmpty }
        guard !tagged.isEmpty, !styles.isEmpty else { return 0 }
        return Double(tagged.count { !$0.isDisjoint(with: styles) }) / Double(tagged.count)
    }
}
