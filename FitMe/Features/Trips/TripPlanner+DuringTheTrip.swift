import FitEngine
import Foundation

/// The trip under way: one slot changes at a time, through the engine's slot search (`PackingOptimizer`'s
/// `soonestSlot` and `redressed`), and nothing replans the days.
extension TripPlanner {
    /// The soonest slot from day `today` on, not worn yet, that the bag dresses with `piece`; from slot `start`,
    /// coming back round to the ones before it.
    func soonestSlot(
        for piece: Item,
        in details: TripDetails,
        closet: [Item],
        profile: StyleProfile,
        today: Int,
        startingAt start: Int = 0
    ) -> SlotChoice? {
        let itemsByID = Self.packableByID(closet)
        return PackingOptimizer(generator: generator, options: options(for: details)).soonestSlot(
            for: itemsByID[piece.id] ?? piece,
            in: Self.slots(of: details, itemsByID: itemsByID),
            trip: Self.engineDays(details),
            bag: details.packedItemIDs.compactMap { itemsByID[$0] },
            fromDay: today,
            startingAt: start,
            profile: profile
        )
    }

    /// The bag without `removed`. Only slots from day `today` on, not worn yet, that wore one of them are dressed
    /// again; one the bag can't dress is left uncovered. Worn outfits and the days gone by stay as they were. Pieces
    /// under "New in your bag" go only where they're already planned: an added piece changes no outfit until the
    /// owner picks one. What was
    /// bought on the trip stays bought, though it's out of the bag.
    func leavingOut(
        _ removed: Set<String>,
        in details: TripDetails,
        closet: [Item],
        profile: StyleProfile,
        today: Int
    ) -> TripDetails {
        var updated = details
        updated.packedItemIDs.removeAll { removed.contains($0) }
        updated.wearSoon.removeAll { removed.contains($0) }
        updated.mustPackItemIDs.subtract(removed)
        updated.checkedOff.subtract(removed)

        let itemsByID = Self.packableByID(closet)
        let pending = Set(updated.pendingWearSoon)
        let wholeCloset = Array(itemsByID.values)
        let packer = PackingOptimizer(generator: generator, options: options(for: details))
        let trip = Self.engineDays(updated)
        for index in updated.outfits.indices {
            let planned = updated.outfits[index]
            guard planned.wornOn == nil, planned.dayIndex >= today, planned.itemIDs.contains(where: removed.contains)
            else { continue }
            // Each slot is dressed with what the ones before it now wear, so the laundry limits hold.
            let slots = Self.slots(of: updated, itemsByID: itemsByID)
            // A piece under "New in your bag" isn't put into a day he hasn't chosen it for; one already planned on
            // this day stays usable there, so a day that only lost its tote keeps its clothes.
            let bag = updated.packedItemIDs
                .filter { !pending.contains($0) || planned.itemIDs.contains($0) }
                .compactMap { itemsByID[$0] }
            let outfit = packer.redressed(
                slot: index,
                of: slots,
                trip: trip,
                bag: bag,
                closet: wholeCloset,
                profile: profile
            )
            // Undressed, it says whether the closet at home has what it takes, as a packed day does.
            let closetCould = outfit == nil && packer.closetCouldDress(
                slot: index,
                of: slots,
                trip: trip,
                bag: bag,
                closet: wholeCloset,
                profile: profile
            )
            updated = Self.dressing(
                index,
                in: updated,
                with: outfit?.outfit,
                needsUnpackedPieces: closetCould,
                profile: profile
            )
        }
        return Self.markingRepeats(in: updated, items: closet)
    }

    /// How many distinct good outfits the bag makes across the trip, counted as packing counts them. During the
    /// trip the bag changes without a replan, so the headline's count is worked out again here.
    func outfitCount(of details: TripDetails, closet: [Item], profile: StyleProfile) -> Int {
        let itemsByID = Self.packableByID(closet)
        return PackingOptimizer(generator: generator, options: options(for: details)).outfitCount(
            packed: details.packedItemIDs.compactMap { itemsByID[$0] },
            trip: Self.engineDays(details),
            profile: profile,
            closet: Self.packable(closet)
        )
    }

    /// Slot `index` wearing `outfit`, or left uncovered without one. Its warmth is judged again for the new outfit.
    /// `needsUnpackedPieces` is for an uncovered slot the closet could dress.
    static func dressing(
        _ index: Int,
        in details: TripDetails,
        with outfit: Outfit?,
        needsUnpackedPieces: Bool = false,
        profile: StyleProfile?
    ) -> TripDetails {
        guard details.outfits.indices.contains(index) else { return details }
        var updated = details
        updated.outfits[index].itemIDs = outfit?.allItems.map(\.id) ?? []
        updated.outfits[index].needsUnpackedPieces = outfit == nil && needsUnpackedPieces
        updated.outfits[index].isTooCold = outfit.map {
            isTooCold($0, for: updated.outfits[index], in: details, profile: profile)
        } ?? false
        return updated
    }

    /// Whether the outfit is too cold for its slot's day, as the rules judge it.
    static func isTooCold(
        _ outfit: Outfit,
        for planned: PlannedOutfit,
        in details: TripDetails,
        profile: StyleProfile?
    ) -> Bool {
        guard let day = details.days[safe: planned.dayIndex] else { return false }
        let context = OutfitContext(
            occasion: planned.occasion,
            weather: day.weather.dressFor,
            date: day.date,
            profile: profile
        )
        return Rules.violations(of: outfit, context: context).contains(.tooCold)
    }

    /// The plan's slots as the engine sees them, in trip order. A piece since deleted from the closet is left out.
    static func slots(of details: TripDetails, itemsByID: [String: Item]) -> [TripSlot] {
        details.outfits.map { planned in
            TripSlot(
                dayIndex: planned.dayIndex,
                occasion: planned.occasion,
                items: planned.itemIDs.compactMap { itemsByID[$0] },
                isWorn: planned.wornOn != nil
            )
        }
    }

    private static func packableByID(_ closet: [Item]) -> [String: Item] {
        Dictionary(packable(closet).map { ($0.id, $0) }) { first, _ in first }
    }
}
