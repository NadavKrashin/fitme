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

    /// Works out the insights for a closet, by a wardrobe's dress codes and staples.
    typealias Analysis = @Sendable ([Item], Wardrobe) async -> ClosetInsights

    /// A piece counts as resting once it hasn't been worn for this long.
    static let restingAfterDays = 60
    /// New pieces get this long before "never worn" is worth mentioning.
    static let settlingInDays = 14

    private(set) var state: State = .idle
    /// A changed closet is being analyzed while the last insights stay on screen. What they suggest buying may
    /// include a piece just deleted, so those suggestions can't be opened until the new ones are in.
    private(set) var isRefreshing = false
    private let analysis: Analysis
    /// The closet the insights are for, or are being worked out for, and whose clothes it holds.
    private var closet: [Item]?
    private var wardrobe: Wardrobe?
    /// Counts analyses: one that finishes after a newer one started is dropped.
    private var latestAnalysis = 0

    convenience init(analyzer: ClosetAnalyzer) {
        self.init(analysis: { await InsightsModel.analyze($0, wardrobe: $1, with: analyzer) })
    }

    init(analysis: @escaping Analysis) {
        self.analysis = analysis
    }

    /// Insights for `closet`, judged by `wardrobe` (nil until it's chosen). The screen asks each time it comes back
    /// into view, after a piece's details for one; the same closet and wardrobe change nothing, and a change keeps the
    /// last insights up until the new ones are ready. Going back to the spinner each time blanked the page and lost
    /// the reader's place.
    func analyze(_ closet: [Item], wardrobe chosen: Wardrobe? = nil) async {
        let wardrobe = Wardrobe(chosen: chosen)
        if let analyzed = self.closet, closet.hasSameDetails(as: analyzed), wardrobe == self.wardrobe {
            return
        }
        self.closet = closet
        self.wardrobe = wardrobe
        latestAnalysis += 1
        let current = latestAnalysis
        switch state {
        case .analyzed: isRefreshing = true
        case .idle, .analyzing: state = .analyzing
        }
        let insights = await analysis(closet, wardrobe)
        guard current == latestAnalysis else { return }
        isRefreshing = false
        state = .analyzed(insights)
    }

    /// Runs off the main actor: it searches every piece in every kind of day, about a second for a big closet.
    @concurrent
    private nonisolated static func analyze(
        _ closet: [Item],
        wardrobe: Wardrobe,
        with analyzer: ClosetAnalyzer
    ) async -> ClosetInsights {
        analyzer.analyze(closet, wardrobe: wardrobe)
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
