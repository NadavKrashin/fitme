import SwiftUI

/// A row that swipes left to reveal one action on its trailing side, like a `List` row's swipe action, for rows that
/// sit in cards instead of a `List`.
///
/// Built on a horizontal scroll view that snaps open or shut, rather than a drag gesture: the system then tells a
/// sideways swipe from scrolling the page.
struct SwipeActionRow<Content: View>: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @ViewBuilder let content: Content

    @ScaledMetric(relativeTo: .caption) private var actionWidth: CGFloat = 92

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                content
                    .containerRelativeFrame(.horizontal)
                    .accessibilityAction(named: title, action)
                Button(action: action) {
                    VStack(spacing: 4) {
                        Image(systemName: systemImage).font(.title3)
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .foregroundStyle(Theme.onTerracotta)
                    .padding(.horizontal, 6)
                    .frame(width: actionWidth)
                    .frame(maxHeight: .infinity)
                    .background(Theme.terracotta, in: .rect(cornerRadius: 14, style: .continuous))
                    .padding(.leading, 8)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true) // offered as an accessibility action on the row instead
            }
            .fixedSize(horizontal: false, vertical: true) // the action is as tall as the row
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

#if DEBUG
#Preview {
    VStack(alignment: .leading) {
        SwipeActionRow(title: "Leave at home", systemImage: "minus.circle") {} content: {
            Text("Navy chinos").padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    .card()
    .padding()
    .editorialCanvas()
}
#endif
