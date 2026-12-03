import Foundation

public enum OutfitFeedback: String, Codable, Sendable {
    case liked, disliked, wore
}

/// How someone feels the temperature, set by them in Settings. FitMe dresses for the day as they feel it: someone
/// who runs cold is dressed as if it were a few degrees colder (another layer, a coat sooner), someone who runs warm
/// as if it were warmer (shorts and tees sooner).
public enum TemperatureFeel: Int, Codable, CaseIterable, Sendable {
    case runsVeryCold = -2, runsCold = -1, average = 0, runsWarm = 1, runsVeryWarm = 2

    /// Degrees added to the feels-like before dressing. A step is about half a warmth band (`Weather.warmthTarget`):
    /// one step changes outfits at the edges of a band, two steps a whole layer.
    public var offsetC: Double {
        Double(rawValue) * 3
    }
}

/// What the engine knows about you: how you feel the temperature (your setting), and what it has learned from your
/// reactions: outfits you rejected, which item pairings you like, and, more loosely, which color pairings, so a liked
/// navy-and-white outfit also lifts other navy-and-white outfits.
///
/// Reactions fade: each loses half its weight every `halfLife`, so what you liked last week counts more than what you
/// liked last year. Fading is the same for every reaction, so one date (`learnedAsOf`) is enough: the affinities hold
/// what was learned as of that date, and reading them on a later date scales them down. Rejected outfits don't fade.
public struct StyleProfile: Codable, Equatable, Sendable {
    /// Item pair key → affinity in -1...1.
    public var pairAffinity: [String: Double]
    /// Color family pair key ("navy|white") → affinity in -1...1.
    public var colorAffinity: [String: Double]
    /// Outfits rejected with ✕ (`Outfit.id`). They're never suggested or planned again.
    public var rejectedOutfitIDs: Set<String>
    /// The date the affinities are counted at. Nil before anything was learned, and in profiles saved before reactions
    /// faded: those count in full until they're given a date.
    public var learnedAsOf: Date?
    /// For a profile saved before reactions faded: the date it was given, until which its reactions counted in full.
    /// Undoing one of them takes back all of it.
    public var countedInFullUntil: Date?
    /// Set by the user, not learned: it survives `forgetLearned()` and doesn't count toward `isEmpty`.
    public var temperatureFeel: TemperatureFeel

    /// A season: a like from three months ago counts half, from a year ago about a sixteenth.
    public static let halfLife: TimeInterval = 90 * 86400

    public init(
        pairAffinity: [String: Double] = [:],
        colorAffinity: [String: Double] = [:],
        rejectedOutfitIDs: Set<String> = [],
        learnedAsOf: Date? = nil,
        countedInFullUntil: Date? = nil,
        temperatureFeel: TemperatureFeel = .average
    ) {
        self.pairAffinity = pairAffinity
        self.colorAffinity = colorAffinity
        self.rejectedOutfitIDs = rejectedOutfitIDs
        self.learnedAsOf = learnedAsOf
        self.countedInFullUntil = countedInFullUntil
        self.temperatureFeel = temperatureFeel
    }

    /// Profiles saved before color learning, rejected outfits, fading or the temperature setting existed lack those
    /// fields.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            pairAffinity: c.decode([String: Double].self, forKey: .pairAffinity),
            colorAffinity: c.decodeIfPresent([String: Double].self, forKey: .colorAffinity) ?? [:],
            rejectedOutfitIDs: c.decodeIfPresent(Set<String>.self, forKey: .rejectedOutfitIDs) ?? [],
            learnedAsOf: c.decodeIfPresent(Date.self, forKey: .learnedAsOf),
            countedInFullUntil: c.decodeIfPresent(Date.self, forKey: .countedInFullUntil),
            temperatureFeel: c.decodeIfPresent(TemperatureFeel.self, forKey: .temperatureFeel) ?? .average
        )
    }

    /// Whether FitMe has learned anything yet. The temperature setting isn't learned, so it doesn't count.
    public var isEmpty: Bool {
        pairAffinity.isEmpty && colorAffinity.isEmpty && rejectedOutfitIDs.isEmpty
    }

    /// Drops everything learned from reactions; keeps the user's own settings.
    public mutating func forgetLearned() {
        self = StyleProfile(temperatureFeel: temperatureFeel)
    }

    /// Gives a profile saved before reactions faded a date: what it learned counts in full as of `date`.
    public mutating func dateUndatedReactions(asOf date: Date) {
        guard learnedAsOf == nil, !isEmpty else { return }
        learnedAsOf = date
        countedInFullUntil = date
    }

    public func rejects(_ outfit: Outfit) -> Bool {
        rejectedOutfitIDs.contains(outfit.id)
    }

    /// Learns from a reaction on `date`. A reaction dated before the last one (a wear logged for an earlier day)
    /// counts as already faded.
    public mutating func record(_ feedback: OutfitFeedback, for outfit: Outfit, on date: Date) {
        if feedback == .disliked {
            rejectedOutfitIDs.insert(outfit.id)
        }
        fade(to: date)
        adjust(outfit, by: Self.Rate(feedback), sign: 1, weight: weight(ofReactionOn: date))
    }

    /// Takes back a reaction recorded on `recordedOn` (an undo, un-saving an outfit, removing a wear): what's left of
    /// it, not a fresh one. Exact unless an affinity had hit its ±1 limit.
    ///
    /// `loggedOn` is when it was logged, if later than the day it's for (a wear logged for a trip day). A reaction
    /// logged before the profile was dated (`countedInFullUntil`) counted in full until then; one logged after it was
    /// added already faded, like any backdated reaction.
    public mutating func revert(
        _ feedback: OutfitFeedback,
        for outfit: Outfit,
        recordedOn: Date,
        loggedOn: Date? = nil
    ) {
        if feedback == .disliked {
            rejectedOutfitIDs.remove(outfit.id)
        }
        let counted = if let cutoff = countedInFullUntil,
                         (loggedOn ?? recordedOn) < cutoff {
            cutoff
        } else {
            recordedOn
        }
        adjust(outfit, by: Self.Rate(feedback), sign: -1, weight: weight(ofReactionOn: counted))
    }

    /// How much of what was learned still counts on `date`, 0...1.
    public func strength(on date: Date) -> Double {
        guard let learnedAsOf, date > learnedAsOf else { return 1 }
        return Self.decay(over: date.timeIntervalSince(learnedAsOf))
    }

    /// Brings the affinities up to `date`.
    private mutating func fade(to date: Date) {
        guard let learnedAsOf, date > learnedAsOf else {
            learnedAsOf = learnedAsOf ?? date
            return
        }
        let factor = strength(on: date)
        pairAffinity = Self.scaled(pairAffinity, by: factor)
        colorAffinity = Self.scaled(colorAffinity, by: factor)
        self.learnedAsOf = date
    }

    /// What a reaction on `date` is worth in the units the affinities are stored in (as of `learnedAsOf`).
    private func weight(ofReactionOn date: Date) -> Double {
        guard let learnedAsOf, date < learnedAsOf else { return 1 }
        return Self.decay(over: learnedAsOf.timeIntervalSince(date))
    }

    private static func decay(over interval: TimeInterval) -> Double {
        pow(0.5, interval / halfLife)
    }

    private static func scaled(_ affinities: [String: Double], by factor: Double) -> [String: Double] {
        affinities.compactMapValues { abs($0 * factor) < negligible ? nil : $0 * factor }
    }

    private mutating func adjust(_ outfit: Outfit, by rate: Rate, sign: Double, weight: Double) {
        for (a, b) in Self.pairs(outfit.coreItems) {
            Self.nudge(&pairAffinity, Self.key(a, b), by: sign * weight * rate.items)
            if let colors = Self.colorKey(a, b) {
                Self.nudge(&colorAffinity, colors, by: sign * weight * rate.colors)
            }
        }
    }

    /// Smaller than any reaction leaves after years of fading; dropped so the profile doesn't grow forever.
    private static let negligible = 0.001

    private static func nudge(_ affinities: inout [String: Double], _ key: String, by delta: Double) {
        let value = min(1, max(-1, (affinities[key] ?? 0) + delta))
        // Drop pairs back at neutral so an undone reaction leaves no trace.
        affinities[key] = abs(value) < negligible ? nil : value
    }

    /// How far one reaction moves each pairing. A dislike counts as much as a like: the rejected outfit itself is
    /// kept out by `rejectedOutfitIDs`, so its pieces only need a nudge. Color pairings learn slowly, from the pattern
    /// across many reactions rather than any single outfit.
    struct Rate {
        let items: Double
        let colors: Double

        init(_ feedback: OutfitFeedback) {
            switch feedback {
            case .liked: (items, colors) = (0.25, 0.05)
            case .disliked: (items, colors) = (-0.25, -0.05)
            case .wore: (items, colors) = (0.15, 0.03)
            }
        }
    }

    public func affinity(_ a: Item, _ b: Item) -> Double {
        pairAffinity[Self.key(a, b)] ?? 0
    }

    /// 0...1, where 0.5 means "no opinion yet": the average opinion over the outfit's pairs of pieces, as it stands
    /// on `date`. An outfit you liked as a whole gets all of its lift; one sharing a pair of pieces with it gets that
    /// pair's share, so a reaction tilts the suggestions instead of reordering every outfit near it. Averaging also
    /// makes a ♥ count the same for three pieces as for five.
    public func affinityScore(_ core: [Item], on date: Date) -> Double {
        let pairs = Self.pairs(core)
        guard !pairs.isEmpty else { return 0.5 }
        // Faded before the cap, as recording a reaction fades the stored values, so both read the same.
        let strength = strength(on: date)
        let signal = pairs.map { a, b in
            min(1, max(-1, strength * (affinity(a, b) + (Self.colorKey(a, b).flatMap { colorAffinity[$0] } ?? 0))))
        }
        return 0.5 + 0.5 * signal.reduce(0, +) / Double(pairs.count)
    }

    /// Color pairings learned strongly enough to mention as they stand on `date`, strongest first.
    public func colorPairings(
        on date: Date,
        minimumStrength: Double = 0.1
    ) -> (liked: [ColorPairing], disliked: [ColorPairing]) {
        let strength = strength(on: date)
        let all = colorAffinity.compactMap { key, stored -> ColorPairing? in
            let value = stored * strength
            let parts = key.split(separator: "|").compactMap { ColorFamily(rawValue: String($0)) }
            guard parts.count == 2, abs(value) >= minimumStrength else { return nil }
            return ColorPairing(first: parts[0], second: parts[1], affinity: value)
        }
        let byStrength = all.sorted { (abs($0.affinity), $0.id) > (abs($1.affinity), $1.id) }
        return (byStrength.filter { $0.affinity > 0 }, byStrength.filter { $0.affinity < 0 })
    }

    static func key(_ a: Item, _ b: Item) -> String {
        a.id < b.id ? "\(a.id)|\(b.id)" : "\(b.id)|\(a.id)"
    }

    static func colorKey(_ a: Item, _ b: Item) -> String? {
        guard let first = a.primaryColor?.family, let second = b.primaryColor?.family else { return nil }
        let names = [first.rawValue, second.rawValue].sorted()
        return "\(names[0])|\(names[1])"
    }

    static func pairs(_ items: [Item]) -> [(Item, Item)] {
        var result: [(Item, Item)] = []
        for i in 0 ..< items.count {
            for j in (i + 1) ..< items.count {
                result.append((items[i], items[j]))
            }
        }
        return result
    }
}

/// Two color families and how much you like seeing them together, in -1...1.
public struct ColorPairing: Identifiable, Hashable, Sendable {
    public let first: ColorFamily
    public let second: ColorFamily
    public let affinity: Double

    public var id: String {
        "\(first.rawValue)|\(second.rawValue)"
    }
}
