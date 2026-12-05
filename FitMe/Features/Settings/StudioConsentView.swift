import SwiftUI

/// Asked the first time photos are added, whatever the answer about Claude: studio photos send photos of clothes to
/// another company's AI, Google's.
struct StudioConsentView: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.terracotta)
                    .accessibilityHidden(true)
                Text("Studio photos")
                    .font(Theme.title(32))
                    .foregroundStyle(Theme.ink)
                Text("FitMe can redraw each piece you add as a clean studio photo, so your outfits look good together. "
                    + "It uses Gemini, an AI made by Google. With your permission, it sends:")
                    .foregroundStyle(Theme.ink)
                ConsentPoint(
                    symbol: "camera",
                    title: "The photo of each piece you add",
                    detail: "cut out or cropped close around the piece, with its name, to draw it again on a plain "
                        + "background."
                )
                ConsentPoint(
                    symbol: "checkmark.seal",
                    title: "That photo and its studio photo, to Claude",
                    detail: "the same part of the photo and the new studio photo go to Claude, Anthropic's AI, to "
                        + "check it's the same piece."
                )
                Text(
                    "A new piece's photo is sent when you add it, and again only if you tap Make a studio photo on "
                        + "it. Photos you check before you buy, and pieces added before studio photos, are never sent. "
                        + "You can switch any piece back to your own photo."
                )
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
                Text("Without it, FitMe still cleans up your photos on your iPhone. You can change this anytime in "
                    + "Settings.")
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
                Button("Allow studio photos") { onAnswer(true) }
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
    StudioConsentView { _ in }
}
#endif
