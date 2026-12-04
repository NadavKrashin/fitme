import Foundation

/// Changes to the bag while the trip is on. None of them replans the days: what's planned stays planned until the
/// owner picks a day for a new piece.
extension TripDetails {
    /// Pieces join the bag as they are, already with the owner, so they're ticked off, and wait under "New in your
    /// bag" for a day to wear them. `bought` marks them bought on the trip. Pieces already in the bag are left as
    /// they are.
    func packing(_ ids: [String], bought: Bool) -> TripDetails {
        var new: [String] = []
        for id in ids where !packedItemIDs.contains(id) && !new.contains(id) {
            new.append(id)
        }
        var updated = self
        updated.packedItemIDs += new
        updated.mustPackItemIDs.formUnion(new)
        updated.checkedOff.formUnion(new)
        updated.wearSoon += new
        if bought {
            updated.boughtOnTrip.formUnion(new)
        }
        return updated
    }

    /// The pieces under "New in your bag" that are still in it: a repack can leave one out.
    var pendingWearSoon: [String] {
        wearSoon.filter(packedItemIDs.contains)
    }

    /// A packed piece goes (back) under "New in your bag": one dismissed earlier, or one packed from home that
    /// should come into the rotation.
    func wearingSoon(_ id: String) -> TripDetails {
        guard packedItemIDs.contains(id), !wearSoon.contains(id) else { return self }
        var updated = self
        updated.wearSoon.append(id)
        return updated
    }

    /// Off "New in your bag"; it stays in the bag.
    func notWearingSoon(_ id: String) -> TripDetails {
        var updated = self
        updated.wearSoon.removeAll { $0 == id }
        return updated
    }

    /// `self` without one edit made during the trip, from `before` to `after`, whatever has changed since: the
    /// pieces it added or took out, their ticks and places under "New in your bag", and the slots it dressed while
    /// they still wear what it put on them. Undo takes back that edit only, not later ones.
    func undoing(from before: TripDetails, to after: TripDetails) -> TripDetails {
        var undone = self
        undone.packedItemIDs = Self.reverted(packedItemIDs, before: before.packedItemIDs, after: after.packedItemIDs)
        undone.wearSoon = Self.reverted(wearSoon, before: before.wearSoon, after: after.wearSoon)
        undone.mustPackItemIDs = Self.reverted(
            mustPackItemIDs,
            before: before.mustPackItemIDs,
            after: after.mustPackItemIDs
        )
        undone.checkedOff = Self.reverted(checkedOff, before: before.checkedOff, after: after.checkedOff)
        undone.boughtOnTrip = Self.reverted(boughtOnTrip, before: before.boughtOnTrip, after: after.boughtOnTrip)
        for index in outfits.indices {
            guard let old = before.outfits[safe: index], let new = after.outfits[safe: index],
                  old.itemIDs != new.itemIDs, outfits[index].itemIDs == new.itemIDs, outfits[index].wornOn == nil
            else { continue }
            undone.outfits[index].itemIDs = old.itemIDs
            undone.outfits[index].isTooCold = old.isTooCold
            undone.outfits[index].needsUnpackedPieces = old.needsUnpackedPieces
        }
        return undone
    }

    /// `current` with what the edit added taken out, and what it took out put back at the end.
    private static func reverted(_ current: [String], before: [String], after: [String]) -> [String] {
        let added = Set(after).subtracting(before)
        let removed = before.filter { !after.contains($0) && !current.contains($0) }
        return current.filter { !added.contains($0) } + removed
    }

    private static func reverted(_ current: Set<String>, before: Set<String>, after: Set<String>) -> Set<String> {
        current.subtracting(after.subtracting(before)).union(before.subtracting(after))
    }
}
