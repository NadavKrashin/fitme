import SwiftUI

/// Above the first suggestions, until the user has said anything about their taste: a way to Your style.
struct StyleInvitationCard: View {
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Make these yours", systemImage: "paintpalette")
                .font(Theme.title(18))
                .foregroundStyle(Theme.ink)
            Text("Tell FitMe the colors you love and the ones you avoid, and it puts the outfits you'd pick first.")
                .font(.callout)
                .foregroundStyle(Theme.inkMuted)
            HStack(spacing: 10) {
                Button("Set my colors", action: onOpen)
                    .buttonStyle(.pill(.primary))
                Button("Not now", action: onDismiss)
                    .buttonStyle(.pill(.quiet))
            }
        }
        .card()
    }
}

#if DEBUG
#Preview {
    StyleInvitationCard(onOpen: {}, onDismiss: {})
        .padding()
        .editorialCanvas()
}
#endif
