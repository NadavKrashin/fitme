import FitEngine
import SwiftUI

/// "New in your bag": a piece added during the trip, and the soonest day it goes in an outfit. Nothing is planned
/// with it until Use this outfit.
struct WearSoonCard: View {
    let model: TripModel
    let item: Item
    let today: Int
    let recordsByID: [String: ItemRecord]

    var body: some View {
        let closet = recordsByID.values.map(\.item)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ItemThumbnail(item: item, image: recordsByID[item.id]?.cutout, size: 56)
                Text(item.name)
                    .font(Theme.title(17))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            switch model.offers[item.id] {
            case let .slot(choice)?:
                if let planned = model.details.outfits[safe: choice.slot] {
                    offer(choice.outfit.outfit, in: planned, closet: closet)
                }
            case .nothingFits?:
                Text("Nothing in your bag goes with it yet")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
                notNow
            case nil:
                ProgressView().tint(Theme.terracotta)
            }
        }
        .card()
    }

    private func offer(_ outfit: Outfit, in planned: PlannedOutfit, closet: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Wear it \(TripModel.when(planned, today: today))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Badge(text: planned.occasion.title, tint: Theme.tint(for: planned.occasion))
            }
            OutfitCollage(outfit: outfit, image: { recordsByID[$0]?.cutout }, height: 180)
            Text(OutfitCard.title(for: outfit))
                .font(Theme.title(17))
                .foregroundStyle(Theme.ink)
            OutfitPiecesCaption(outfit: outfit)
            if let layerNote = StyleSummary.layerNote(for: outfit) {
                LayerNoteLine(text: layerNote)
            }
            HStack(spacing: 10) {
                Button("Use this outfit") { model.useOffer(for: item, closet: closet) }
                    .buttonStyle(.pill(.primary))
                Button("Another day") { model.anotherDay(for: item, closet: closet) }
                    .buttonStyle(.pill(.quiet))
            }
            notNow
        }
    }

    private var notNow: some View {
        Button("Not now") { model.notNow(item.id) }
            .font(.callout.weight(.semibold))
            .foregroundStyle(Theme.terracotta)
    }
}
