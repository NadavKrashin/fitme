import Foundation

/// A set of items worn together, ordered outermost-first (the order a flat-lay collage stacks them).
public struct Outfit: Identifiable, Hashable, Sendable {
    public let items: [Item]

    public init(items: [Item]) {
        self.items = items.sorted { ($0.category.layerOrder, $0.id) < ($1.category.layerOrder, $1.id) }
    }

    public var id: String {
        items.map(\.id).joined(separator: "+")
    }

    public func item(in category: ItemCategory) -> Item? {
        items.first { $0.category == category }
    }

    public func items(in category: ItemCategory) -> [Item] {
        items.filter { $0.category == category }
    }

    public var top: Item? {
        item(in: .top)
    }

    public var bottom: Item? {
        item(in: .bottom)
    }

    public var onePiece: Item? {
        item(in: .onePiece)
    }

    public var midLayer: Item? {
        item(in: .midLayer)
    }

    public var outerwear: Item? {
        item(in: .outerwear)
    }

    public var shoes: Item? {
        item(in: .shoes)
    }

    public var coreItems: [Item] {
        items.filter { $0.category.isCore }
    }

    /// The piece that makes an outfit feel "different" from another: its top, or its one-piece.
    public var baseKey: String {
        (onePiece ?? top)?.id ?? id
    }

    public func contains(_ item: Item) -> Bool {
        items.contains(item)
    }
}

public struct ScoredOutfit: Identifiable, Hashable, Sendable {
    public let outfit: Outfit
    public let breakdown: ScoreBreakdown
    /// False for the warmest the closet can do on a day colder than anything in it (see
    /// `OutfitGenerator.warmestFallback`): the outfit is right in every other way, but a coat is missing.
    public let isWarmEnough: Bool

    public init(outfit: Outfit, breakdown: ScoreBreakdown, isWarmEnough: Bool = true) {
        self.outfit = outfit
        self.breakdown = breakdown
        self.isWarmEnough = isWarmEnough
    }

    public var id: String {
        outfit.id
    }

    public var score: Double {
        breakdown.total
    }

    /// The score as people read it.
    public var rating: MatchRating {
        MatchRating(score: score)
    }

    public static func == (lhs: ScoredOutfit, rhs: ScoredOutfit) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// How good an outfit looks, in words: what the app shows instead of a percentage. Every outfit that passes `Rules`
/// scores between about 66 and 100, so a percentage read as high for everything.
///
/// Cut-offs from probing two closets (the demo closet and the test fixtures) on every occasion, from -5° to 35° in
/// 5° steps, dry and wet (2026-12-02). The best suggestion rated great in 68–78% of those days, and fair in at most 2%:
/// a run in freezing rain with only a field jacket. Swap options, which people compare, split about 45/40/15.
public enum MatchRating: Int, Comparable, CaseIterable, Sendable {
    case fair, good, great

    static let greatFrom = 90.0
    static let goodFrom = 82.0

    public init(score: Double) {
        self = score >= Self.greatFrom ? .great : score >= Self.goodFrom ? .good : .fair
    }

    public static func < (lhs: MatchRating, rhs: MatchRating) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
