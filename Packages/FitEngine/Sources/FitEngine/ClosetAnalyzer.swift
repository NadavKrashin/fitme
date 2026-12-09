import Foundation

/// What a closet can do as a whole: how many looks each piece is part of, and which missing pieces would unlock the
/// most new outfits.
///
/// A look is a base (top and bottom, or a one-piece) with shoes; layers change with the weather, so the same base and
/// shoes under a coat in winter and on their own in summer count once. A look counts when it makes a good outfit
/// (as good as the packer requires) on at least one typical kind of day. A missing piece is judged by the new
/// outfits it adds: looks on kinds of day the closet can't dress them for yet, so a coat counts for the cold days
/// it makes wearable, not for looks that already work without it. Taste learned from reactions is ignored: this is
/// about what the pieces can do, not what was liked last week.
public struct ClosetAnalyzer: Sendable {
    public var generator: OutfitGenerator
    public var scoreThreshold: Double

    /// Pieces in fewer looks than this are hard to style.
    public static let fewLooks = 3
    /// A hard-to-style piece that a new item gives outfits to counts as this many extra outfits when ranking gaps:
    /// wearing what's already owned matters more than more ways to wear what already works.
    static let rescueValue = 4

    /// A smaller beam than daily suggestions use: every piece is searched in every kind of day it suits, and the
    /// count only needs to tell a workhorse from a piece that matches nothing.
    public init(
        generator: OutfitGenerator = OutfitGenerator(beamWidth: 30),
        scoreThreshold: Double = PackingOptions().scoreThreshold
    ) {
        self.generator = generator
        self.scoreThreshold = scoreThreshold
    }

    /// The kinds of day a closet is judged against, by the wardrobe's dress codes (a women's formal look needs no
    /// jacket). Work, dates and travel dress like smart casual and casual, so they'd only count the same looks
    /// again. The profile carries the wardrobe and nothing else (`StyleProfile.wardrobeOnly`): taste learned or
    /// stated isn't about what the pieces can do.
    public static func typicalDays(for wardrobe: Wardrobe) -> [OutfitContext] {
        let weathers = [28.0, 20, 13, 4].map { Weather(feelsLikeC: $0) }
        let everyday: [Occasion] = [.casual, .smartCasual, .formal, .sport]
        let date = Date(timeIntervalSince1970: 0)
        let day = { (occasion: Occasion, weather: Weather) in
            OutfitContext(occasion: occasion, weather: weather, date: date, profile: .wardrobeOnly(wardrobe))
        }
        return everyday.flatMap { occasion in weathers.map { day(occasion, $0) } } + [day(.beach, weathers[0])]
    }

    /// `candidates` are the pieces considered for Best next buy; nil for the wardrobe's staples.
    public func analyze(
        _ closet: [Item],
        wardrobe: Wardrobe = .menswear,
        candidates: [Item]? = nil,
        gapLimit: Int = 3
    ) -> ClosetInsights {
        let baseline = baseline(for: closet, wardrobe: wardrobe)
        let gaps = (candidates ?? GapCatalog.staples(for: wardrobe))
            .filter { !Self.owns(baseline.pieces, $0) }
            .compactMap { gap(for: $0, baseline: baseline) }
            .sorted { ($0.rank, $1.item.id) > ($1.rank, $0.item.id) }

        return ClosetInsights(
            looksByItem: baseline.looksByItem,
            totalLooks: baseline.totalLooks,
            gaps: Array(gaps.prefix(gapLimit))
        )
    }

    /// What a closet can already do: every good outfit of every piece of clothing and pair of shoes on the typical
    /// days. The slow part of judging a closet (about a second for a big one), so it's worked out once for a closet
    /// and shared by everything asked of it.
    public func baseline(for closet: [Item], wardrobe: Wardrobe = .menswear) -> Baseline {
        let pieces = Self.wearable(closet)
        var dressingsByItem: [String: Set<Dressing>] = [:]
        var outfits: [Dressing: [ScoredOutfit]] = [:]
        for item in pieces where item.category.isCore {
            let found = goodOutfits(with: item, in: pieces, wardrobe: wardrobe)
            dressingsByItem[item.id] = Set(found.map(\.dressing))
            for (dressing, scored) in found where !(outfits[dressing] ?? []).contains(where: { $0.id == scored.id }) {
                outfits[dressing, default: []].append(scored)
            }
        }
        let looksByItem = dressingsByItem.mapValues { Set($0.map(\.look)).count }
        return Baseline(
            wardrobe: wardrobe,
            pieces: pieces,
            looksByItem: looksByItem,
            hardToStyle: Set(looksByItem.filter { $0.value < Self.fewLooks }.keys),
            outfits: outfits,
            totalLooks: Set(outfits.keys.map(\.look)).count
        )
    }

    /// What a closet can already do (see `baseline(for:)`). Opaque: only the analyzer reads it.
    public struct Baseline: Sendable {
        /// Whose dress codes the typical days were judged by; a piece is judged against it by the same.
        let wardrobe: Wardrobe
        /// The closet, with laundry counted as wearable.
        let pieces: [Item]
        /// Core item id → how many looks it's part of.
        let looksByItem: [String: Int]
        /// Pieces in fewer than `fewLooks` looks.
        let hardToStyle: Set<String>
        /// The good outfits found for each look on each typical day: with and without a layer, and once for each
        /// piece's search that found them. An extra is judged against them.
        let outfits: [Dressing: [ScoredOutfit]]
        /// Distinct looks across the closet, whatever the day.
        let totalLooks: Int
    }

    /// A look worn on one of the typical kinds of day.
    struct Dressing: Hashable {
        let day: Int
        let look: String
    }

    /// Every good outfit that includes `item`, on each typical day it suits, best first within a day.
    func goodOutfits(
        with item: Item,
        in pool: [Item],
        wardrobe: Wardrobe = .menswear
    ) -> [(dressing: Dressing, scored: ScoredOutfit)] {
        Self.typicalDays(for: wardrobe).enumerated().flatMap { day, context in
            guard Rules.isEligible(item, for: context) else { return [(dressing: Dressing, scored: ScoredOutfit)]() }
            return generator.build(from: pool, context: context, mustInclude: item, beam: generator.beamWidth)
                .filter { $0.score >= scoreThreshold }
                .map { (Dressing(day: day, look: Self.lookKey($0.outfit)), $0) }
        }
    }

    private func gap(for candidate: Item, baseline: Baseline) -> GapSuggestion? {
        var added = Set<Dressing>()
        var partners: [String: Int] = [:]
        var bestPerDay: [Int: Outfit] = [:]
        for (dressing, scored) in goodOutfits(
            with: candidate,
            in: baseline.pieces + [candidate],
            wardrobe: baseline.wardrobe
        ) where baseline.outfits[dressing] == nil {
            // A look can come out twice for one day (with and without a layer); count its partners once.
            guard added.insert(dressing).inserted else { continue }
            for item in scored.outfit.items where item != candidate {
                partners[item.id, default: 0] += 1
            }
            if bestPerDay[dressing.day] == nil {
                bestPerDay[dressing.day] = scored.outfit
            }
        }
        guard !added.isEmpty else { return nil }
        let pairsWith = Self.mostFirst(partners)
        return GapSuggestion(
            item: candidate,
            newOutfits: added.count,
            pairsWith: pairsWith,
            rescues: pairsWith.filter(baseline.hardToStyle.contains),
            examples: Self.examples(from: bestPerDay, wardrobe: baseline.wardrobe)
        )
    }

    /// Item ids by how often they came up, most first; ties by id.
    static func mostFirst(_ counts: [String: Int]) -> [String] {
        counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    /// How many example outfits a suggestion carries.
    public static let exampleLimit = 3

    /// A few of the new outfits to show, each a different look, in the order of the kinds of day. As many occasions
    /// as the looks allow get one each (an occasion gives up its best look when that is another's only one); then
    /// more days of the same occasions fill up to the limit.
    static func examples(from bestPerDay: [Int: Outfit], wardrobe: Wardrobe = .menswear) -> [GapExample] {
        let typicalDays = Self.typicalDays(for: wardrobe)
        let days = bestPerDay.keys.sorted()
        let look = { (day: Int) in bestPerDay[day].map(lookKey) ?? "" }
        var daysByOccasion: [Occasion: [Int]] = [:]
        var occasions: [Occasion] = []
        for day in days {
            let occasion = typicalDays[day].occasion
            if daysByOccasion[occasion] == nil {
                occasions.append(occasion)
            }
            daysByOccasion[occasion, default: []].append(day)
        }

        // One look per occasion, as a matching: an occasion takes its first free day, or the day of an occasion that
        // can move to another look.
        var dayOfOccasion: [Occasion: Int] = [:]
        func place(_ occasion: Occasion, _ tried: inout Set<String>) -> Bool {
            for day in daysByOccasion[occasion] ?? [] where tried.insert(look(day)).inserted {
                let holder = dayOfOccasion.first { look($0.value) == look(day) }?.key
                if let holder, !place(holder, &tried) {
                    continue
                }
                dayOfOccasion[occasion] = day
                return true
            }
            return false
        }
        for occasion in occasions {
            var tried = Set<String>()
            _ = place(occasion, &tried)
        }

        var chosen = Array(dayOfOccasion.values.sorted().prefix(exampleLimit))
        for day in days where chosen.count < exampleLimit && !chosen.contains(where: { look($0) == look(day) }) {
            chosen.append(day)
        }
        return chosen.sorted().compactMap { day in
            bestPerDay[day].map { GapExample(outfit: $0, context: typicalDays[day]) }
        }
    }

    /// The base and shoes of an outfit, without its weather layers.
    static func lookKey(_ outfit: Outfit) -> String {
        [outfit.onePiece ?? outfit.top, outfit.bottom, outfit.shoes].compactMap { $0?.id }.joined(separator: "+")
    }

    /// Laundry is temporary, so a piece in the wash still counts.
    static func wearable(_ closet: [Item]) -> [Item] {
        closet.map { item in
            var available = item
            available.isAvailable = true
            return available
        }
    }

    /// True when the closet already has something close enough to play the same part: same category (a skirt and
    /// trousers aren't the same part), a similar main color, and about as dressy and warm.
    static func owns(_ closet: [Item], _ candidate: Item) -> Bool {
        guard let color = candidate.primaryColor else { return false }
        return closet.contains { item in
            item.category == candidate.category && item.isSkirt == candidate.isSkirt
                && abs(item.formality - candidate.formality) <= 1
                && abs(item.warmth - candidate.warmth) <= 1
                && (item.primaryColor.map { $0.lab.distance(to: color.lab) < similarColor } ?? false)
        }
    }

    /// OKLab distance under which two colors read as the same in a closet (navy chinos vs. navy jeans).
    private static let similarColor = 0.1
}

/// One outfit a suggested piece would make, and the kind of day it's for.
public struct GapExample: Sendable {
    public let outfit: Outfit
    public let context: OutfitContext
}

extension GapExample: Equatable {
    public static func == (lhs: GapExample, rhs: GapExample) -> Bool {
        lhs.outfit == rhs.outfit && lhs.context.occasion == rhs.context.occasion
            && lhs.context.weather == rhs.context.weather
    }
}

public struct ClosetInsights: Equatable, Sendable {
    /// Core item id → how many looks it's part of.
    public let looksByItem: [String: Int]
    /// Distinct looks across the whole closet.
    public let totalLooks: Int
    /// The missing pieces that would add the most, best first.
    public let gaps: [GapSuggestion]

    /// Ids of pieces in fewer than `ClosetAnalyzer.fewLooks` looks, fewest first.
    public var hardToStyle: [String] {
        looksByItem.filter { $0.value < ClosetAnalyzer.fewLooks }
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }
            .map(\.key)
    }

    /// Ids of the pieces in the most looks, most first.
    public func workhorses(limit: Int = 5) -> [String] {
        Array(looksByItem.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key))
    }
}

/// A piece the closet doesn't have, and what it would add.
public struct GapSuggestion: Identifiable, Equatable, Sendable {
    public let item: Item
    /// Looks on kinds of day the closet can't dress them for without it.
    public let newOutfits: Int
    /// Closet item ids it goes with in those outfits, the most outfits together first.
    public let pairsWith: [String]
    /// Hard-to-style pieces it would give new outfits to.
    public let rescues: [String]
    /// A few of those outfits, to show what it would do.
    public let examples: [GapExample]

    public var id: String {
        item.id
    }

    var rank: Int {
        newOutfits + ClosetAnalyzer.rescueValue * rescues.count
    }
}
