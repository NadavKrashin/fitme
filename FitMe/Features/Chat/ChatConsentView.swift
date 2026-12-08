import SwiftUI

/// Asked the first time the chat is opened, also of people who allowed Claude: the chat sends what they write and
/// photos that may show them, which the first permission said nothing about.
struct ChatConsentView: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.terracotta)
                    .accessibilityHidden(true)
                Text("Before you chat")
                    .font(Theme.title(32))
                    .foregroundStyle(Theme.ink)
                Text("The stylist is Claude, an AI made by Anthropic. In this chat, FitMe sends:")
                    .foregroundStyle(Theme.ink)
                ConsentPoint(
                    symbol: "text.bubble",
                    title: "What you write",
                    detail: "and the stylist's earlier answers, so it can follow the conversation."
                )
                ConsentPoint(
                    symbol: "hanger",
                    title: "Descriptions of your clothes",
                    detail: "the pieces in your closet, the taste you set, and today's weather when FitMe has it. "
                        + "Not their photos."
                )
                ConsentPoint(
                    symbol: "camera",
                    title: "Photos, when you attach them",
                    detail: "sent with that message, not with later ones. They may show you."
                )
                Text("The conversation is kept on this iPhone. New chat deletes it.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
                Link("Read the privacy policy", destination: PrivacyLinks.policy)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button("Allow chat") { onAnswer(true) }
                    .buttonStyle(.pill(.primary))
                    .frame(maxWidth: .infinity)
                Button("Not now") { onAnswer(false) }
                    .buttonStyle(.pill(.quiet))
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
            .background(Theme.canvas)
        }
        .background(Theme.canvas)
        .tint(Theme.terracotta)
        .interactiveDismissDisabled()
    }
}

#if DEBUG
#Preview {
    ChatConsentView { _ in }
}
#endif
