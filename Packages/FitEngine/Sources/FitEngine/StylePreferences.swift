import Foundation

/// What someone thinks of a color, as they told FitMe.
public enum ColorOpinion: String, CaseIterable, Sendable {
    case loved, fine, avoided
}

/// How someone likes their clothes to sit: a leaning, not a rule.
public enum FitLeaning: String, Codable, CaseIterable, Sendable {
    case fitted, relaxed

    /// A piece cut the way they like: slim for fitted, relaxed or oversized for relaxed. Regular is neither liked
    /// nor disliked: it is also what a piece is tagged when nobody looked.
    public func likes(_ fit: Fit) -> Bool {
        self == .fitted ? fit == .slim : fit.isLoose
    }

    /// A piece cut the opposite way.
    public func dislikes(_ fit: Fit) -> Bool {
        self == .fitted ? fit.isLoose : fit == .slim
    }
}

/// Taste the user stated themselves (Your style), as opposed to what FitMe learned from their reactions: colors they
/// love or avoid, the styles they lean to, and whether they like their clothes fitted or relaxed. It reorders outfits
/// and never removes one: a small closet must still dress every day. Colors are the main color of each piece of
/// clothing and of the shoes.
public struct StylePreferences: Codable, Equatable, Sendable {
    public private(set) var lovedColors: Set<ColorFamily>
    public private(set) var avoidedColors: Set<ColorFamily>
    public private(set) var styles: Set<StyleTag>
    /// Fitted, relaxed, or nil for no preference. Any of the three can follow any other, so it is set directly.
    public var fit: FitLeaning?
    /// Men's, women's or both; nil until the person chooses (`Wardrobe(chosen:)` says what that styles). Kept here
    /// because it is theirs, like their taste, but it isn't taste: `isEmpty` and `score` leave it out, and
    /// `withoutStatedTaste` keeps it.
    public var wardrobe: Wardrobe?

    /// Holds what `set` and `toggle` hold, also for preferences built or decoded whole: a color given as both loved
    /// and avoided is loved (what its chip shows), and styles beyond `maxStyles` are dropped, last in `styleChoices`
    /// first.
    public init(
        lovedColors: Set<ColorFamily> = [],
        avoidedColors: Set<ColorFamily> = [],
        styles: Set<StyleTag> = [],
        fit: FitLeaning? = nil,
        wardrobe: Wardrobe? = nil
    ) {
        self.fit = fit
        self.wardrobe = wardrobe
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
            styles: c.decodeIfPresent(Set<StyleTag>.self, forKey: .styles) ?? [],
            fit: c.decodeIfPresent(FitLeaning.self, forKey: .fit),
            wardrobe: c.decodeIfPresent(Wardrobe.self, forKey: .wardrobe)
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
        lovedColors.isEmpty && avoidedColors.isEmpty && styles.isEmpty && fit == nil
    }

    /// The same person with no taste stated: what a search uses when taste must not decide which outfits it finds.
    /// The wardrobe stays, since it decides the dress codes those outfits are judged by.
    public var withoutStatedTaste: StylePreferences {
        StylePreferences(wardrobe: wardrobe)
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
    /// With every part at its best the three sum to 0.95, and at their worst to -1: nothing is ever clipped, so a
    /// fit leaning takes nothing from what was said about colors or styles.
    static let fitShare = 0.3
    /// An outfit all in loved colors earns this much of the color share; one avoided piece that shows can cost all
    /// of it. "Not this" is the stronger statement.
    static let lovedCredit = 0.5

    /// How well an outfit's clothes suit the stated taste: 0...1, where 0.5 is "no opinion" (and what an empty
    /// preference always gives).
    public func score(_ clothes: [Item]) -> Double {
        let signal = Self.colorShare * colorSignal(clothes) + Self.styleShare * styleSignal(clothes)
            + Self.fitShare * fitSignal(clothes)
        return 0.5 + 0.5 * min(1, max(-1, signal))
    }

    /// How much of the outfit is cut the way the user likes, less how much is cut the opposite way: -1...1, by how
    /// much each piece of clothing shows. Regular pieces count as part of the outfit and for neither side, so one
    /// relaxed layer over regular clothes is a small lift and an outfit all relaxed a full one. 0 with no leaning.
    public func fitSignal(_ clothes: [Item]) -> Double {
        guard let fit else { return 0 }
        var (liked, opposite, all) = (0.0, 0.0, 0.0)
        for piece in clothes where piece.category.hasFit {
            let weight = Self.prominence(of: piece.category)
            all += weight
            liked += fit.likes(piece.fit) ? weight : 0
            opposite += fit.dislikes(piece.fit) ? weight : 0
        }
        return all > 0 ? (liked - opposite) / all : 0
    }

    /// Whether the outfit's top and bottom are both cut the way the user likes: their silhouette, which the order
    /// then doesn't mark down for being all loose or all slim (`OutfitScorer`).
    public func likesSilhouette(of outfit: Outfit) -> Bool {
        guard let fit, let top = outfit.top, let bottom = outfit.bottom else { return false }
        return fit.likes(top.fit) && fit.likes(bottom.fit)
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
