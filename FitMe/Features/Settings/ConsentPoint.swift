import SwiftUI

/// One thing a permission sends: an icon, what it is, and what for.
struct ConsentPoint: View {
    let symbol: String
    let title: String
    let detail: String
    /// Room for the icon, growing with the text size so large icons don't overlap the text.
    @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.terracotta)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Theme.ink)
                Text(detail).font(.subheadline).foregroundStyle(Theme.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
