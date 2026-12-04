import SwiftUI

/// Asked once, before anything is sent to Claude: what goes to Anthropic, for what, and that FitMe works without it.
struct AIConsentView: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "sparkles")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.terracotta)
                    .accessibilityHidden(true)
                Text("Before you start")
                    .font(Theme.title(32))
                    .foregroundStyle(Theme.ink)
                Text("FitMe uses Claude, an AI made by Anthropic. With your permission, it sends:")
                    .foregroundStyle(Theme.ink)
                ConsentPoint(
                    symbol: "camera",
                    title: "Photos of clothes you add, or check before you buy",
                    detail: "and the shop page you pick with Find online, to name each piece and tag its colors, fit "
                        + "and fabric."
                )
                ConsentPoint(
                    symbol: "text.bubble",
                    title: "Descriptions of your clothes",
                    detail: "with the occasion and the weather, when you ask the stylist or check a bag. No photos."
                )
                Text("The stylist chat sends more, and asks you first. So do studio photos, drawn by Google's AI.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
                Text("Your calendar never leaves your iPhone, and the weather only uses your approximate location.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
                Text("Without Claude you tag clothes yourself, and outfit suggestions still work. You can change this "
                    + "anytime in Settings.")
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
                Button("Allow AI") { onAnswer(true) }
                    .buttonStyle(.pill(.primary))
                    .frame(maxWidth: .infinity)
                Button("Continue without AI") { onAnswer(false) }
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
    AIConsentView { _ in }
}
#endif
