import FitEngine
import SwiftUI

/// Pieces to tap on and off, each with a check mark.
struct ItemSelectionGrid: View {
    let items: [Item]
    let recordsByID: [String: ItemRecord]
    @Binding var selection: Set<String>
    /// Fades the pieces that are off, for questions where most are expected to be on ("what did you wear?").
    var dimsUnselected = false

    private static let thumbnailSize: CGFloat = 96

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(items) { item in
                let isOn = selection.contains(item.id)
                Button {
                    if isOn {
                        selection.remove(item.id)
                    } else {
                        selection.insert(item.id)
                    }
                } label: {
                    VStack(spacing: 6) {
                        ItemThumbnail(item: item, image: recordsByID[item.id]?.cutout, size: Self.thumbnailSize)
                            .opacity(dimsUnselected && !isOn ? 0.45 : 1)
                            .overlay {
                                if isOn {
                                    RoundedRectangle(cornerRadius: Self.thumbnailSize * 0.2)
                                        .strokeBorder(Theme.sageInk, lineWidth: 2)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isOn ? Theme.sageInk : Theme.inkMuted)
                                    .background(Theme.card, in: .circle)
                                    .padding(4)
                                    .accessibilityHidden(true)
                            }
                        Text(item.name)
                            .font(.caption)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
