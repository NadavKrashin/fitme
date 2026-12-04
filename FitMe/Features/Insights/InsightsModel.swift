import FitEngine
import Foundation
import Observation

/// What the closet can and can't do: hard-to-style pieces, the best next buy, workhorses, pieces resting in the
/// closet, and the taste FitMe has learned.
@MainActor
@Observable
final class InsightsModel {
    /// Not Equatable on purpose. `Item ==` is identity, so an analysis of a renamed piece would compare equal to
    /// the last one, and an Equatable state isn't announced when it's set to an equal value: the old name would stay.
    enum State {
        case idle
        case analyzing
        case analyzed(ClosetInsights)
    }

    /// Works out the insights for a closet.
    typealias Analysis = @Sendable ([Item]) async -> ClosetInsights

    /// A piece counts as resting once it hasn't been worn for this long.
    static let restingAfterDays = 60
    /// New pieces get this long before "never worn" is worth mentioning.
    static let settlingInDays = 14

    private(set) var state: State = .idle
    /// A changed closet is being analyzed while the last insights stay on screen. What they suggest buying may
    /// include a piece just deleted, so those suggestions can't be opened until the new ones are in.
    private(set) var isRefreshing = false
    private let analysis: Analysis
    /// The closet the insights are for, or are being worked out for.
    private var closet: [Item]?
    /// Counts analyses: one that finishes after a newer one started is dropped.
    private var latestAnalysis = 0

    convenience init(analyzer: ClosetAnalyzer) {
        self.init(analysis: { await InsightsModel.analyze($0, with: analyzer) })
    }

    init(analysis: @escaping Analysis) {
        self.analysis = analysis
    }

    /// Insights for `closet`. The screen asks each time it comes back into view, after a piece's details for one;
    /// the same closet changes nothing, and a changed one keeps the last insights up until the new ones are ready.
    /// Going back to the spinner each time blanked the page and lost the reader's place.
    func analyze(_ closet: [Item]) async {
        guard !Self.isSame(closet, as: self.closet) else { return }
        self.closet = closet
        latestAnalysis += 1
        let current = latestAnalysis
        switch state {
        case .analyzed: isRefreshing = true
        case .idle, .analyzing: state = .analyzing
        }
        let insights = await analysis(closet)
        guard current == latestAnalysis else { return }
        isRefreshing = false
        state = .analyzed(insights)
    }

    /// `Item ==` is identity, so the pieces are compared field by field. Wear counts too: how recently a piece was
    /// worn moves outfits with it up or down, and so the looks counted. Order doesn't: two pieces with the same name
    /// can come back from the store either way round.
    private static func isSame(_ closet: [Item], as other: [Item]?) -> Bool {
        guard let other, closet.count == other.count else { return false }
        let byID = { (items: [Item]) in items.sorted { $0.id < $1.id } }
        return zip(byID(closet), byID(other)).allSatisfy { $0.hasSameDetails(as: $1) }
    }

    /// Runs off the main actor: it searches every piece in every kind of day, about a second for a big closet.
    @concurrent
    private nonisolated static func analyze(_ closet: [Item], with analyzer: ClosetAnalyzer) async -> ClosetInsights {
        analyzer.analyze(closet)
    }

    /// Pieces never worn since they settled in, then pieces not worn for a while, longest first.
    static func resting(_ records: [ItemRecord], now: Date = .now, calendar: Calendar = .current) -> [ItemRecord] {
        let daysSince = { (date: Date) in calendar.dateComponents([.day], from: date, to: now).day ?? 0 }
        let neverWorn = records
            .filter { $0.lastWorn == nil && daysSince($0.addedAt) >= settlingInDays }
            .sorted { ($0.addedAt, $0.itemID) < ($1.addedAt, $1.itemID) }
        let notLately = records
            .compactMap { record in record.lastWorn.map { (record, $0) } }
            .filter { daysSince($0.1) >= restingAfterDays }
            .sorted { ($0.1, $0.0.itemID) < ($1.1, $1.0.itemID) }
            .map(\.0)
        return neverWorn + notLately
    }
}
