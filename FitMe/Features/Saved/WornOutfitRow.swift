import FitEngine
import SwiftUI

/// A logged wear: a small flat-lay (and the photo kept of it, a swipe away), what it was, a way to keep a photo of
/// you in it, and a way to take the wear back.
struct WornOutfitRow: View {
    let entry: WearEntry
    let outfit: Outfit
    var image: (String) -> Data? = { _ in nil }
    let onOpen: () -> Void
    let onRemove: () -> Void
    @State private var isConfirmingTakeBack = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            OutfitLook(outfit: outfit, image: image, height: 110, entry: entry, onOpen: onOpen)
                .frame(width: 130)
            VStack(alignment: .leading, spacing: 6) {
                if let occasion = entry.occasion {
                    Badge(text: occasion.title, tint: Theme.tint(for: occasion))
                }
                Text(OutfitCard.title(for: outfit))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                WearPhotoButton(entry: entry)
                Button("Didn't wear it", systemImage: "arrow.uturn.backward") {
                    // Taking a wear back deletes the photo kept with it, so that asks first.
                    if !entry.hasPhoto {
                        onRemove()
                    } else {
                        isConfirmingTakeBack = true
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.terracotta)
            }
            Spacer(minLength: 0)
        }
        .takeBackConfirmation(isPresented: $isConfirmingTakeBack, action: onRemove)
    }
}
