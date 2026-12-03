import Foundation

public enum ItemCategory: String, Codable, CaseIterable, Sendable {
    /// `accessory` holds what isn't styled yet (jewelry, watches, sunglasses): it's kept in the closet and never worn
    /// by an outfit.
    case outerwear, midLayer, top, onePiece, bottom, shoes, bag, hat, scarf, belt, accessory

    /// Items that make up the outfit itself: the clothes and the shoes.
    public var isCore: Bool {
        switch self {
        case .outerwear, .midLayer, .top, .onePiece, .bottom, .shoes: true
        case .bag, .hat, .scarf, .belt, .accessory: false
        }
    }

    /// Clothing has a fit (how it's cut to sit on the body); shoes and accessories have none to judge.
    public var hasFit: Bool {
        isCore && self != .shoes
    }

    /// Accessories chosen to finish an outfit once its clothes are (`Finishing`).
    public var isExtra: Bool {
        switch self {
        case .bag, .hat, .scarf, .belt: true
        case .outerwear, .midLayer, .top, .onePiece, .bottom, .shoes, .accessory: false
        }
    }

    /// Everything outfits and trips use: clothes, shoes and extras.
    public var isStyled: Bool {
        isCore || isExtra
    }

    /// Outermost first: the order a flat-lay collage stacks pieces from top to bottom.
    public var layerOrder: Int {
        switch self {
        case .outerwear: 0
        case .midLayer: 1
        case .top: 2
        case .onePiece: 3
        case .bottom: 4
        case .shoes: 5
        case .bag: 6
        case .hat: 7
        case .scarf: 8
        case .belt: 9
        case .accessory: 10
        }
    }
}

public enum ItemPattern: String, Codable, CaseIterable, Sendable {
    case solid, textured, stripe, check, floral, graphic, print, other

    public var isBold: Bool {
        self != .solid && self != .textured
    }
}

public enum Fit: String, Codable, CaseIterable, Sendable {
    case slim, regular, relaxed, oversized

    public var isLoose: Bool {
        self == .relaxed || self == .oversized
    }
}

/// What a piece is made of, as far as it changes how and when it's worn.
public enum Fabric: String, Codable, CaseIterable, Sendable {
    case cotton, linen, wool, cashmere, flannel, corduroy, denim, silk, leather, suede, canvas, fleece, technical, other

    /// How comfortable the fabric is at a feels-like temperature, beyond its weight: linen is summer cloth, thin in
    /// the cold even under a layer; flannel, corduroy, cashmere and fleece are cool-weather cloth, heavy in the heat;
    /// wool is fine until it's properly hot.
    func seasonalFit(feelsLike t: Double) -> Double {
        switch self {
        case .linen: t < 10 ? 0.4 : (t < 16 ? 0.7 : 1)
        case .flannel, .corduroy, .cashmere, .fleece: t >= 28 ? 0.4 : (t >= 24 ? 0.7 : 1)
        case .wool: t >= 27 ? 0.7 : 1
        default: 1
        }
    }

    /// Fabrics no formal outfit is made of.
    var isCasualOnly: Bool {
        [.denim, .canvas, .fleece, .technical].contains(self)
    }
}

public enum StyleTag: String, Codable, CaseIterable, Sendable {
    case minimal, classic, street, sporty, preppy, boho, edgy, romantic, outdoor, swim
}

extension [Item] {
    /// The pieces' average dress code; nil for none.
    var meanFormality: Double? {
        isEmpty ? nil : Double(map(\.formality).reduce(0, +)) / Double(count)
    }
}

/// One color of an item, as measured from its photo.
public struct ItemColor: Codable, Hashable, Sendable {
    public let hex: String
    /// Share of the item's visible area, 0...1.
    public let proportion: Double
    public let lab: OKLab
    public let lch: OKLCH

    public init(hex: String, proportion: Double = 1) {
        self.hex = hex
        self.proportion = proportion
        lab = OKLab(RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5))
        lch = lab.lch
    }

    enum CodingKeys: String, CodingKey { case hex, proportion }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            hex: c.decode(String.self, forKey: .hex),
            proportion: c.decodeIfPresent(Double.self, forKey: .proportion) ?? 1
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(hex, forKey: .hex)
        try c.encode(proportion, forKey: .proportion)
    }
}

/// A piece of clothing in the closet.
public struct Item: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var category: ItemCategory
    public var subcategory: String?
    /// Dominant colors, largest share first.
    public var colors: [ItemColor]
    public var pattern: ItemPattern
    /// 1 = gym/lounge, 2 = casual, 3 = smart casual, 4 = dressy, 5 = black tie.
    public var formality: Int
    /// 1 = very light (tee, shorts, sandals) ... 5 = heavy (wool coat, puffer).
    public var warmth: Int
    public var fit: Fit
    public var isStatement: Bool
    public var styleTags: Set<StyleTag>
    public var waterResistant: Bool
    /// Unknown for items tagged before fabric was recorded; unknown fabric changes nothing.
    public var fabric: Fabric?
    /// False while the item is in the laundry or otherwise unavailable.
    public var isAvailable: Bool
    public var wearCount: Int
    public var lastWorn: Date?

    public init(
        id: String,
        name: String,
        category: ItemCategory,
        subcategory: String? = nil,
        colors: [ItemColor],
        pattern: ItemPattern = .solid,
        formality: Int,
        warmth: Int,
        fit: Fit = .regular,
        isStatement: Bool = false,
        styleTags: Set<StyleTag> = [],
        waterResistant: Bool = false,
        fabric: Fabric? = nil,
        isAvailable: Bool = true,
        wearCount: Int = 0,
        lastWorn: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.subcategory = subcategory
        self.colors = colors.sorted { $0.proportion > $1.proportion }
        self.pattern = pattern
        self.formality = formality
        self.warmth = warmth
        self.fit = fit
        self.isStatement = isStatement
        self.styleTags = styleTags
        self.waterResistant = waterResistant
        self.fabric = fabric
        self.isAvailable = isAvailable
        self.wearCount = wearCount
        self.lastWorn = lastWorn
    }

    enum CodingKeys: String, CodingKey {
        case id, name, category, subcategory, colors, pattern, formality, warmth, fit
        case isStatement, styleTags, waterResistant, fabric, isAvailable, wearCount, lastWorn
    }

    /// Optional fields fall back to defaults so hand-written fixtures and AI tagging output stay short.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            name: c.decode(String.self, forKey: .name),
            category: c.decode(ItemCategory.self, forKey: .category),
            subcategory: c.decodeIfPresent(String.self, forKey: .subcategory),
            colors: c.decode([ItemColor].self, forKey: .colors),
            pattern: c.decodeIfPresent(ItemPattern.self, forKey: .pattern) ?? .solid,
            formality: c.decode(Int.self, forKey: .formality),
            warmth: c.decode(Int.self, forKey: .warmth),
            fit: c.decodeIfPresent(Fit.self, forKey: .fit) ?? .regular,
            isStatement: c.decodeIfPresent(Bool.self, forKey: .isStatement) ?? false,
            styleTags: c.decodeIfPresent(Set<StyleTag>.self, forKey: .styleTags) ?? [],
            waterResistant: c.decodeIfPresent(Bool.self, forKey: .waterResistant) ?? false,
            fabric: c.decodeIfPresent(Fabric.self, forKey: .fabric),
            isAvailable: c.decodeIfPresent(Bool.self, forKey: .isAvailable) ?? true,
            wearCount: c.decodeIfPresent(Int.self, forKey: .wearCount) ?? 0,
            lastWorn: c.decodeIfPresent(Date.self, forKey: .lastWorn)
        )
    }

    public static func == (lhs: Item, rhs: Item) -> Bool {
        lhs.id == rhs.id
    }

    /// Whether every field matches. `==` is identity (the same piece of clothing however it's tagged), so an editor
    /// compares with this to notice that a tag changed.
    public func hasSameDetails(as other: Item) -> Bool {
        id == other.id && name == other.name && category == other.category && subcategory == other.subcategory
            && colors == other.colors && pattern == other.pattern && formality == other.formality
            && warmth == other.warmth && fit == other.fit && isStatement == other.isStatement
            && styleTags == other.styleTags && waterResistant == other.waterResistant && fabric == other.fabric
            && isAvailable == other.isAvailable && wearCount == other.wearCount && lastWorn == other.lastWorn
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// Part of a suit, by its name ("suit jacket", "suit trousers"); not a tracksuit, swimsuit or jumpsuit.
    public var isSuitPiece: Bool {
        let words = "\(name) \(subcategory ?? "")".lowercased()
        let lookalikes = ["tracksuit", "swimsuit", "jumpsuit", "sweatsuit", "boilersuit"]
        return words.contains("suit") && !lookalikes.contains(where: words.contains)
    }

    public var primaryColor: ItemColor? {
        colors.first
    }

    /// Colors large enough to read at a glance: the primary color plus any taking a quarter of the item or more.
    public var significantColors: [ItemColor] {
        colors.enumerated().filter { $0.offset == 0 || $0.element.proportion >= 0.25 }.map(\.element)
    }

    /// Relative suitcase space, used by the packing optimizer.
    public var packingCost: Double {
        switch category {
        case .top, .hat: return 1.0
        case .onePiece: return 1.3
        case .bottom, .midLayer, .bag: return 1.5
        case .outerwear: return warmth >= 4 ? 4.0 : 2.5
        case .shoes: return 3.0
        case .scarf, .accessory: return 0.5
        case .belt: return 0.3
        }
    }

    /// Worn at most once between washes on a trip: the top or one-piece, and any statement piece of clothing (a
    /// repeated red trouser reads as "the same outfit again" even with a different shirt). Extras repeat freely.
    public var isWornOncePerCycle: Bool {
        category == .top || category == .onePiece || (isStatement && category.isCore)
    }
}
