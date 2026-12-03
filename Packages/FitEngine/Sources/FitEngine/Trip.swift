import Foundation

public struct TripDay: Codable, Hashable, Sendable {
    public var date: Date
    public var weather: Weather
    /// What the day holds, in order (e.g. sightseeing, then dinner).
    public var occasions: [Occasion]

    public init(date: Date, weather: Weather, occasions: [Occasion]) {
        self.date = date
        self.weather = weather
        self.occasions = occasions
    }
}

public struct PackingOptions: Hashable, Sendable {
    public var maxShoes = 3
    public var maxOuterwear = 2
    public var maxItems: Int?
    /// Minimum score for an outfit to count as "good enough to plan a day around".
    public var scoreThreshold = 62.0
    /// Wash every N days; nil means no laundry during the trip.
    public var laundryEveryNDays: Int?
    /// Tops and one-pieces are worn once per laundry cycle; bottoms can repeat up to this many times.
    public var maxWearsPerBottom = 3
    /// How many past trips each item was packed for and never worn (item id → count). Each such trip makes the
    /// item costlier to pack, so habitual "just in case" pieces stay home unless they're really needed.
    public var packedUnworn: [String: Int] = [:]
    /// Item ids the user will bring whatever the plan says. They start the bag, are planned into days like any other
    /// piece, and are never pruned; the rest of the bag is packed around them.
    public var mustPack: Set<String> = []

    public init() {}

    /// A carry-on: two pairs of shoes and one coat.
    public static var carryOn: PackingOptions {
        var options = PackingOptions()
        options.maxShoes = 2
        options.maxOuterwear = 1
        return options
    }

    /// The suitcase cost of packing `item`, after its history of coming home unworn.
    public func cost(of item: Item) -> Double {
        item.packingCost * (1 + Self.unwornPenalty * Double(packedUnworn[item.id, default: 0]))
    }

    /// Extra cost per trip an item came home unworn: three such trips double it.
    static let unwornPenalty = 1.0 / 3
}

/// One outfit slot on one day of the trip.
public struct SlotAssignment: Hashable, Sendable {
    public var dayIndex: Int
    public var date: Date
    public var occasion: Occasion
    public var outfit: ScoredOutfit?
    /// True when the only option repeats a piece beyond the wear limits.
    public var exceedsWearLimit: Bool
    /// For a slot left undressed: true when the closet could dress it but the bag can't (the shoe or jacket limit, or
    /// the pieces the user is bringing, kept what it needs at home). False when the closet lacks something.
    public var closetCouldDress = false
}

public struct PackingResult: Sendable {
    public var items: [Item]
    public var assignments: [SlotAssignment]
    /// Distinct good outfits the packed items make across the whole trip.
    public var outfitCount: Int

    public var uncovered: [SlotAssignment] {
        assignments.filter { $0.outfit == nil }
    }

    /// Slots dressed in the warmest the bag has, which still isn't warm enough: a coat is missing.
    public var tooCold: [SlotAssignment] {
        assignments.filter { $0.outfit?.isWarmEnough == false }
    }

    public var summary: String {
        let covered = assignments.count - uncovered.count
        return "\(items.count) items → \(outfitCount) outfits → \(covered)/\(assignments.count) slots covered"
    }
}

public struct EssentialItem: Hashable, Sendable {
    public let name: String
    public let count: Int
}

/// Non-clothing basics, counted from trip length and laundry.
public enum Essentials {
    public static func checklist(
        days: Int,
        laundryEveryNDays: Int? = nil,
        occasions: Set<Occasion> = []
    ) -> [EssentialItem] {
        // One per day until the next wash, plus a spare.
        let perCycle = min(days, laundryEveryNDays ?? days) + 1
        var list = [
            EssentialItem(name: "Underwear", count: perCycle),
            EssentialItem(name: "Socks", count: perCycle),
            EssentialItem(name: "Sleepwear", count: 1),
        ]
        if occasions.contains(.beach) {
            list.append(EssentialItem(name: "Swimwear", count: 1))
        }
        if !occasions.isDisjoint(with: [.sport, .hike]) {
            list.append(EssentialItem(name: "Sports socks", count: min(days, 3)))
        }
        return list
    }
}
