import Foundation

/// The second half of packing: once the clothes are chosen and every day has its outfit, the extras.
extension PackingOptimizer {
    /// Most extras of one kind the packer adds on its own: a day bag and an evening bag, a brown belt and a black
    /// one. Pieces the user is bringing don't count.
    static let maxChosenPerExtraKind = 2

    /// The planned bag with each day's outfit finished from the extras in it. With a closet to choose from, the
    /// extras that finish the most days are packed first, kind by kind in the finishing order, each day judged in its
    /// own weather with the extras already chosen for it; without one (a bag edited by hand), only what's in the bag
    /// is worn.
    func finished(
        _ result: PackingResult,
        trip: [TripDay],
        profile: StyleProfile?,
        choosingFrom closet: [Item]?
    ) -> PackingResult {
        let slots = result.assignments.indices.compactMap { index -> Slot? in
            let assignment = result.assignments[index]
            guard let outfit = assignment.outfit?.outfit else { return nil }
            let weather = trip[assignment.dayIndex].weather
            return Slot(
                index: index,
                outfit: outfit,
                context: OutfitContext(
                    occasion: assignment.occasion,
                    weather: weather,
                    date: assignment.date,
                    profile: profile
                )
            )
        }
        var bag = result.items
        var dressed = slots
        for kind in Finishing.order {
            let brought = bag.filter { $0.category == kind }
            let candidates = (closet ?? []).filter { $0.category == kind && !bag.contains($0) }
            let room = options.maxItems.map { max(0, $0 - bag.count) } ?? Self.maxChosenPerExtraKind
            let chosen = bestChoice(
                of: candidates,
                beyond: brought,
                for: dressed,
                upTo: min(room, Self.maxChosenPerExtraKind)
            )
            bag += chosen
            dressed = dressed.map { slot in
                let extra = Finishing.options(kind, for: slot.outfit, from: brought + chosen, context: slot.context)
                    .first
                return slot.wearing([extra].compactMap(\.self))
            }
        }

        var finished = result
        finished.items = bag.sorted { ($0.category.layerOrder, $0.id) < ($1.category.layerOrder, $1.id) }
        for slot in dressed {
            finished.assignments[slot.index].outfit = result.assignments[slot.index].outfit?.wearing(slot.outfit)
        }
        return finished
    }

    /// An outfit slot being finished: its place in the plan, the outfit so far, and the day it's worn on.
    private struct Slot {
        let index: Int
        let outfit: Outfit
        let context: OutfitContext

        func wearing(_ extras: [Item]) -> Slot {
            Slot(index: index, outfit: Outfit(items: outfit.allItems + extras), context: context)
        }
    }

    /// The none, one or two `candidates` to pack beyond the `brought` extras of their kind: the choice that finishes
    /// the most slots, then the fewest pieces, then the least suitcase (pieces that came home unworn cost more), then
    /// the best fit. Every single and pair is compared: greedy picks can miss a pair that covers more between them.
    private func bestChoice(
        of candidates: [Item],
        beyond brought: [Item],
        for slots: [Slot],
        upTo room: Int
    ) -> [Item] {
        let fits = { (extra: Item) in
            slots.map { Finishing.fit(of: extra, with: $0.outfit, context: $0.context) }
        }
        let broughtFits = brought.map(fits)
        let ranked = candidates.sorted { $0.id < $1.id }.map { (item: $0, fits: fits($0)) }

        var choices: [[Int]] = [[]]
        if room >= 1 {
            choices += ranked.indices.map { [$0] }
        }
        if room >= 2 {
            choices += ranked.indices.flatMap { first in ((first + 1) ..< ranked.count).map { [first, $0] } }
        }

        var best: (choice: [Int], value: ChoiceValue)?
        for choice in choices {
            let perPiece = broughtFits + choice.map { ranked[$0].fits }
            let perSlot = slots.indices.map { slot in perPiece.compactMap { $0[slot] }.max() }
            let value = ChoiceValue(
                finished: perSlot.count { $0 != nil },
                pieces: choice.count,
                cost: choice.map { options.cost(of: ranked[$0].item) }.reduce(0, +),
                fit: perSlot.compactMap(\.self).reduce(0, +)
            )
            // Choices come in ID order, so the first of equals is kept.
            if best.map({ value.isBetter(than: $0.value) }) ?? true {
                best = (choice, value)
            }
        }
        return best?.choice.map { ranked[$0].item } ?? []
    }

    private struct ChoiceValue {
        let finished: Int
        let pieces: Int
        let cost: Double
        let fit: Double

        func isBetter(than other: ChoiceValue) -> Bool {
            if finished != other.finished {
                return finished > other.finished
            }
            if pieces != other.pieces {
                return pieces < other.pieces
            }
            if abs(cost - other.cost) > 1e-9 {
                return cost < other.cost
            }
            return fit > other.fit + 1e-9
        }
    }
}
