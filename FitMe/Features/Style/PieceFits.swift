import FitEngine
import Foundation
import Observation
import os
import SwiftData

/// The fits chosen on "Set the fit of your pieces", kept until the screen is left and then written together: Today
/// works its suggestions out again once for the lot, not after every tap.
@MainActor
@Observable
final class PieceFits {
    /// The rows' order, by item id. A row stays where it is while its fit is changed.
    private(set) var order: [String] = []
    /// Fits chosen and not saved yet, by item id.
    private(set) var chosen: [String: Fit] = [:]
    /// True after a save that failed. The choices are kept, and the next save tries them again.
    private(set) var saveFailed = false
    /// How many saves have failed: each one is worth telling the user about, also the second in a row.
    private(set) var failedSaves = 0

    func fit(of record: ItemRecord) -> Fit {
        chosen[record.itemID] ?? record.fit
    }

    func choose(_ fit: Fit, for record: ItemRecord) {
        chosen[record.itemID] = fit
    }

    /// A new visit to the list: the rows are sorted afresh, the pieces tagged Regular first.
    func open(with closet: [Item]) {
        order = StyleSummary.fitListOrder(closet)
    }

    /// Brings the rows in step with the closet during a visit: new clothes join, and pieces deleted or filed as
    /// something with no fit leave. Rows already listed don't move.
    func reconcile(with closet: [Item]) {
        order = StyleSummary.fitListOrder(closet, keeping: order)
    }

    /// Writes the chosen fits that differ from what a piece has, and only the fit, in one save. True when something
    /// was saved. On a failed save the records are put back as they were and the choices stay, to be tried again.
    @discardableResult
    func commit(to records: [ItemRecord], in context: ModelContext) -> Bool {
        // Clothes only: a piece filed as shoes since it was tapped (a retry after a failed save) has no fit to set.
        let changes = records.filter(\.category.hasFit).compactMap { record in
            chosen[record.itemID].flatMap { $0 == record.fit ? nil : (record: record, from: record.fit, to: $0) }
        }
        guard !changes.isEmpty else {
            chosen = [:]
            saveFailed = false
            return false
        }
        for change in changes {
            change.record.fit = change.to
        }
        do {
            try context.save()
            chosen = [:]
            saveFailed = false
            return true
        } catch {
            Logger.today.error("Couldn't save the fits: \(String(describing: error))")
            for change in changes {
                change.record.fit = change.from
            }
            saveFailed = true
            failedSaves += 1
            return false
        }
    }
}
