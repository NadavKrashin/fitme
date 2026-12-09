import FitEngine
import SwiftUI

/// An outfit the stylist showed, as a card that works as in Saved: Wear this, Save and See pieces, with the
/// occasion the stylist named. No rating: that is the engine's for today, and this outfit may be for another day.
struct ChatOutfitCard: View {
    let outfit: Outfit
    let occasion: Occasion
    /// Whose dress codes the outfit is scored by.
    let wardrobe: Wardrobe?
    let why: String
    let image: (String) -> Data?
    let isSaved: Bool
    /// Today's wear of this outfit: taking it back acts on this exact wear.
    let wornToday: WearEntry?
    let recorder: FeedbackRecorder
    @Binding var toast: Toast?
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Badge(text: occasion.title, tint: Theme.tint(for: occasion))
            OutfitCard(
                outfit: ScoredOutfit(
                    outfit: outfit,
                    breakdown: OutfitScorer().score(
                        outfit,
                        context: OutfitContext(occasion: occasion, profile: .wardrobeOnly(wardrobe))
                    )
                ),
                image: image,
                reason: why.isEmpty ? nil : why,
                isSaved: isSaved,
                wornToday: wornToday,
                onToggleSave: toggleSaved,
                onWear: toggleWorn,
                onOpen: onOpen,
                showsRating: false
            )
        }
    }

    private func toggleSaved() {
        if isSaved {
            recorder.unlike(outfit)
            toast = Toast(symbol: "heart.slash", message: "Removed from saved")
        } else {
            recorder.like(outfit, occasion: occasion)
            toast = Toast(symbol: "heart.fill", message: "Saved. You'll see more like this.")
        }
    }

    private func toggleWorn() {
        if let wornToday {
            recorder.unwear(wornToday)
            toast = Toast(symbol: "arrow.uturn.backward", message: "Removed from what you wore")
        } else {
            let logged = recorder.wear(outfit, occasion: occasion)
            toast = Toast(symbol: "checkmark.circle.fill", message: "Logged as today's outfit") {
                recorder.undoWear(logged)
            }
        }
    }
}
