import SwiftUI

/// One message: the user's as a bubble on the trailing side, with its photo; the stylist's as text on the leading
/// side, followed by the outfits it showed.
struct ChatMessageRow<OutfitCard: View>: View {
    @Environment(\.dependencies) private var dependencies
    let message: ChatMessage
    @ViewBuilder let outfitCard: (StoredChatOutfit) -> OutfitCard
    @State private var isViewingPhoto = false

    /// The photo as shown in the bubble; the full-screen view uses it as sent (`ChatPhoto.maxPixels`).
    private let bubblePixels = 600

    var body: some View {
        switch message.author {
        case .user: userBubble
        case .stylist: stylistReply
        }
    }

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let photo = picture(maxPixels: bubblePixels) {
                Button { isViewingPhoto = true } label: {
                    // Clipped as fitted, then framed: clipping the frame would cut the corners unevenly.
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 16, style: .continuous))
                        .frame(maxWidth: 220, maxHeight: 280, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Your photo")
                .accessibilityHint("Shows it full screen")
            }
            if !message.text.isEmpty {
                // Only the words follow their direction: the bubble stays on the trailing side.
                Text(message.text)
                    .layoutDirection(following: message.text)
                    .foregroundStyle(Theme.onTerracotta)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.terracotta, in: .rect(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .fullScreenCover(isPresented: $isViewingPhoto) {
            if let photo = picture(maxPixels: ChatPhoto.maxPixels) {
                PhotoViewer(picture: photo, caption: "Your photo")
            }
        }
    }

    private var stylistReply: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !message.text.isEmpty {
                // The full-width frame is inside the override, so a short Hebrew reply starts at the column's right.
                Text(message.text)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutDirection(following: message.text)
            }
            ForEach(Array(message.outfits.enumerated()), id: \.offset) { _, outfit in
                outfitCard(outfit)
            }
        }
        .padding(.trailing, 24)
    }

    /// Decoded once and kept: a message is drawn again on every scroll.
    private func picture(maxPixels: Int) -> UIImage? {
        guard let photo = message.photo else { return nil }
        return dependencies.thumbnails.image(
            for: "chat-\(message.messageID.uuidString)",
            data: photo,
            maxPixels: maxPixels
        )
    }
}

#if DEBUG
#Preview("Right to left") {
    let question = ChatMessage(order: 0, author: .user, text: "מה ללבוש לארוחת ערב?")
    let answer = ChatMessage(
        order: 1,
        author: .stylist,
        text: "שתי אפשרויות לארוחת ערב רגועה: אחת קצת יותר מסודרת ואחת קלילה. כמה קר יהיה בערב?"
    )
    return VStack(spacing: 18) {
        ChatMessageRow(message: question) { _ in EmptyView() }
        ChatMessageRow(message: answer) { _ in EmptyView() }
    }
    .padding(.horizontal, Theme.gutter)
    .environment(\.dependencies, .preview())
}
#endif
