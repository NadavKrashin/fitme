import SwiftUI

/// One message: the user's as a bubble on the trailing side, with its photos; the stylist's as text on the leading
/// side, followed by the outfits it showed.
struct ChatMessageRow<OutfitCard: View>: View {
    @Environment(\.dependencies) private var dependencies
    let message: ChatMessage
    @ViewBuilder let outfitCard: (StoredChatOutfit) -> OutfitCard
    /// The photo tapped, by its place in the message, shown full screen.
    @State private var viewing: PhotoIndex?

    /// The photo as shown in the bubble; the full-screen view uses it as sent (`ChatPhoto.maxPixels`).
    private let bubblePixels = 600
    /// Each of several photos, in a grid two across.
    private let tileSide: CGFloat = 108

    var body: some View {
        switch message.author {
        case .user: userBubble
        case .stylist: stylistReply
        }
    }

    private var userBubble: some View {
        let photos = message.photos
        return VStack(alignment: .trailing, spacing: 8) {
            if photos.count == 1, let photo = picture(photos[0], at: 0, maxPixels: bubblePixels) {
                Button { viewing = PhotoIndex(value: 0) } label: {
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
            } else if photos.count > 1 {
                photoGrid(photos)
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
        .fullScreenCover(item: $viewing) { index in
            let pictures = photos.enumerated().compactMap { picture($1, at: $0, maxPixels: ChatPhoto.maxPixels) }
            if !pictures.isEmpty {
                PhotoViewer(pictures: pictures, showing: min(index.value, pictures.count - 1), caption: "Your photo")
            }
        }
    }

    /// Several photos as square tiles, two across, in the order sent; each opens full screen where it was tapped.
    private func photoGrid(_ photos: [Data]) -> some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(Array(stride(from: 0, to: photos.count, by: 2)), id: \.self) { start in
                GridRow {
                    ForEach(start ..< min(start + 2, photos.count), id: \.self) { index in
                        tile(photos[index], at: index, of: photos.count)
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
    }

    private func tile(_ photo: Data, at index: Int, of count: Int) -> some View {
        Button { viewing = PhotoIndex(value: index) } label: {
            Group {
                if let picture = picture(photo, at: index, maxPixels: bubblePixels) {
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFill()
                } else {
                    Theme.card
                }
            }
            .frame(width: tileSide, height: tileSide)
            .clipped()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Your photo \(index + 1) of \(count)")
        .accessibilityHint("Shows it full screen")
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

    /// Decoded once and kept: a message is drawn again on every scroll. Keyed by the photo's place too, or every
    /// photo of a message would show as its first.
    private func picture(_ photo: Data, at index: Int, maxPixels: Int) -> UIImage? {
        dependencies.thumbnails.image(
            for: "chat-\(message.messageID.uuidString)-\(index)",
            data: photo,
            maxPixels: maxPixels
        )
    }
}

/// Which of a message's photos is shown full screen.
private struct PhotoIndex: Identifiable {
    let value: Int

    var id: Int {
        value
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
