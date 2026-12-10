import SwiftUI

/// An example of adding a piece: a photo taken on a bed, and the studio photo FitMe made of it. With studio photos
/// off, the photo alone, since that's all FitMe would keep of it.
struct AddClothesExample: View {
    let showsStudio: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the labels don't fit side by side: one above the other.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            picture(Image(.examplePhoto).resizable().scaledToFill(), label: "Your photo")
            if showsStudio {
                Image(systemName: dynamicTypeSize.isAccessibilitySize ? "arrow.down" : "arrow.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.terracotta)
                picture(
                    Theme.photoTile.overlay { Image(.exampleStudio).resizable().scaledToFit().padding(10) },
                    label: "In your closet"
                )
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(
            showsStudio
                ? "A denim jacket photographed on a bed, and the same jacket as a clean studio photo."
                : "A denim jacket photographed on a bed."
        )
    }

    /// The two pictures share one shape and width, so the pair reads as before and after.
    private func picture(_ image: some View, label: String) -> some View {
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay { image }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 1)
                }
            Text(label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
        }
        .frame(maxWidth: 150)
    }
}

#if DEBUG
#Preview {
    VStack(spacing: 32) {
        AddClothesExample(showsStudio: true)
        AddClothesExample(showsStudio: false)
    }
    .padding()
    .background(Theme.canvas)
}
#endif
