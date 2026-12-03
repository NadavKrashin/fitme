import FitEngine
import SwiftUI

/// An item's cutout photo, or a swatch of its colors with a category glyph when there's no photo yet.
struct ItemThumbnail: View {
    @Environment(\.dependencies) private var dependencies
    let item: Item
    var image: Data?
    var size: CGFloat = 56
    /// Collages lay cutouts directly on the card, without a tile behind each one.
    var isFramed = true

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: isFramed ? size * 0.2 : 0))
            .overlay {
                if isFramed {
                    RoundedRectangle(cornerRadius: size * 0.2)
                        .strokeBorder(Theme.line, lineWidth: 1)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(item.name)
    }

    @ViewBuilder
    private var content: some View {
        if let image, let uiImage = dependencies.thumbnails.image(for: "\(item.id)-\(image.count)", data: image) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .background(isFramed ? Theme.photoTile : .clear)
        } else {
            swatch
        }
    }

    /// A watch or jewelry is drawn in its metal: the colors a photo measured on it are reflections.
    private var swatch: some View {
        let colors = item.isJudgedByMetal ? item.metal?.swatch ?? [] : item.significantColors
        return HStack(spacing: 0) {
            ForEach(colors, id: \.hex) { $0.swiftUIColor }
        }
        .overlay {
            CategoryGlyph(category: item.category, size: size * 0.4)
                .foregroundStyle(colors.first?.contrastingColor ?? Theme.ink)
        }
    }
}

/// The glyph on a piece without a photo: its category's SF Symbol, or drawn trousers for bottoms.
private struct CategoryGlyph: View {
    let category: ItemCategory
    let size: CGFloat

    var body: some View {
        if let symbol = category.symbolName {
            Image(systemName: symbol).font(.system(size: size))
        } else {
            TrousersGlyph()
                .stroke(style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.95, height: size * 1.15)
        }
    }
}

/// A pair of trousers in outline, in the weight of the SF Symbols beside it: a waistband and two legs.
private struct TrousersGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let point = { (x: CGFloat, y: CGFloat) in
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.12, 0.04))
        path.addLine(to: point(0.88, 0.04))
        path.addLine(to: point(1, 0.96))
        path.addLine(to: point(0.62, 0.96))
        path.addLine(to: point(0.5, 0.34))
        path.addLine(to: point(0.38, 0.96))
        path.addLine(to: point(0, 0.96))
        path.closeSubpath()
        path.move(to: point(0.1, 0.19))
        path.addLine(to: point(0.9, 0.19))
        return path
    }
}

#if DEBUG
#Preview {
    HStack {
        ForEach(PreviewData.items.prefix(4)) { ItemThumbnail(item: $0) }
    }
    .padding()
    .environment(\.dependencies, .preview())
}
#endif
