import FitEngine
import SwiftData
import SwiftUI

/// An outfit as it's shown where it's suggested or looked back on: its flat-lay and, a swipe away, the photo of you
/// wearing it, when you kept one. Without a photo it is the flat-lay alone.
struct OutfitLook: View {
    let outfit: Outfit
    /// Cutout photo for an item id, when one exists.
    var image: (String) -> Data? = { _ in nil }
    var height: CGFloat = 240
    /// The wear whose photo to show (a row of what was worn). Without one, the latest photo kept of this outfit.
    var entry: WearEntry?
    /// Opens the outfit's pieces from the flat-lay.
    var onOpen: (() -> Void)?

    var body: some View {
        if let entry {
            LookPages(outfit: outfit, image: image, height: height, wear: entry, onOpen: onOpen)
        } else {
            LatestLook(outfit: outfit, image: image, height: height, onOpen: onOpen)
        }
    }
}

/// The flat-lay with the latest photo kept of the outfit, whenever it was worn.
private struct LatestLook: View {
    let outfit: Outfit
    let image: (String) -> Data?
    let height: CGFloat
    let onOpen: (() -> Void)?
    @Query private var wears: [WearEntry]

    init(outfit: Outfit, image: @escaping (String) -> Data?, height: CGFloat, onOpen: (() -> Void)?) {
        self.outfit = outfit
        self.image = image
        self.height = height
        self.onOpen = onOpen
        let outfitID = outfit.id
        // Only wears with a photo, told by its date: the photos themselves aren't read to choose one.
        _wears = Query(filter: #Predicate<WearEntry> { $0.outfitID == outfitID && $0.photoAddedAt != nil })
    }

    var body: some View {
        LookPages(
            outfit: outfit,
            image: image,
            height: height,
            wear: WearEntry.latestWithPhoto(of: outfit.id, in: wears),
            onOpen: onOpen
        )
    }
}

/// The flat-lay, and the wear's photo as a second page when it has one.
private struct LookPages: View {
    private enum Page: Hashable {
        case flatLay, photo
    }

    @Environment(\.dependencies) private var dependencies
    @Environment(\.displayScale) private var displayScale
    let outfit: Outfit
    let image: (String) -> Data?
    let height: CGFloat
    let wear: WearEntry?
    let onOpen: (() -> Void)?
    @State private var page: Page? = .flatLay
    @State private var isViewingPhoto = false

    var body: some View {
        if let wear, let picture = picture(of: wear, tall: height) {
            let caption = wear.photoCaption()
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    flatLay
                        .modifier(turning(to: .photo, named: "Show the photo of you", pageNumber: 1))
                        .containerRelativeFrame(.horizontal)
                        .id(Page.flatLay)
                    photo(picture, caption: caption)
                        .modifier(turning(to: .flatLay, named: "Show the flat-lay", pageNumber: 2))
                        .containerRelativeFrame(.horizontal)
                        .id(Page.photo)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            .overlay(alignment: .bottom) { dots }
            .fullScreenCover(isPresented: $isViewingPhoto) {
                WearPhotoViewer(picture: self.picture(of: wear, tall: nil) ?? picture, caption: caption)
            }
        } else {
            flatLay
        }
    }

    /// The wear's photo, decoded once and kept (a card is drawn again on every scroll), and no larger than it's
    /// shown: for a page `tall` points high, or as kept (`WearPhoto.maxPixels`) for the full-screen view.
    private func picture(of wear: WearEntry, tall: CGFloat?) -> UIImage? {
        guard let addedAt = wear.photoAddedAt, let data = wear.photo else { return nil }
        // The wear, and which photo of it: a replacement is a new key.
        let moments = [wear.wornOn, addedAt].map { String($0.timeIntervalSinceReferenceDate) }
        let key = "wear-\(wear.outfitID)-\(moments.joined(separator: "-"))"
        // Half as much again as the height: a photo taken sideways is wider than the page is tall.
        let pixels = tall.map { Int(($0 * displayScale * 1.5).rounded(.up)) } ?? WearPhoto.maxPixels
        return dependencies.thumbnails.image(for: key, data: data, maxPixels: min(pixels, WearPhoto.maxPixels))
    }

    @ViewBuilder private var flatLay: some View {
        if let onOpen {
            Button(action: onOpen) {
                OutfitCollage(outfit: outfit, image: image, height: height)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every piece")
        } else {
            OutfitCollage(outfit: outfit, image: image, height: height)
        }
    }

    /// The dots are for the eye. VoiceOver hears that there are two pages and gets an action to the other one.
    private func turning(to other: Page, named name: String, pageNumber: Int) -> some ViewModifier {
        PageTurning(pageNumber: pageNumber, name: name) {
            withAnimation { page = other }
        }
    }

    /// The whole photo, never cropped: it's kept to see the outfit head to toe. As tall as the flat-lay beside it.
    private func photo(_ picture: UIImage, caption: String) -> some View {
        Button {
            isViewingPhoto = true
        } label: {
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: .infinity)
                .frame(height: height - Self.dotsRoom)
                .padding(.top, OutfitCollage.verticalPadding)
                .padding(.bottom, OutfitCollage.verticalPadding + Self.dotsRoom)
                .background(Theme.photoBackdrop, in: .rect(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topLeading) {
                    // In a row of what was worn the photo is small and the day is the heading above it: a label
                    // there would cover the face.
                    if height >= Self.captionedFrom {
                        Text(caption)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.card, in: .capsule)
                            .padding(10)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo: \(caption)")
        .accessibilityHint("Shows it full screen")
    }

    /// The shortest photo that carries its "You, today" label.
    private static let captionedFrom: CGFloat = 160

    /// How much shorter the photo is than the flat-lay, so the dots under it sit on the backdrop, not on the photo.
    private static let dotsRoom: CGFloat = 6

    /// Which of the two pages is showing. Not color alone: the current one is also larger.
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach([Page.flatLay, .photo], id: \.self) { dot in
                Circle()
                    .fill(page == dot ? Theme.ink : Theme.inkMuted.opacity(0.4))
                    .frame(width: page == dot ? 7 : 5, height: page == dot ? 7 : 5)
            }
        }
        .padding(.bottom, 5)
        .animation(.easeOut(duration: 0.15), value: page)
        .accessibilityHidden(true)
    }
}

/// What VoiceOver gets in place of the dots: which of the two pages this is, and an action that turns to the other.
private struct PageTurning: ViewModifier {
    let pageNumber: Int
    let name: String
    let turn: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityValue("Page \(pageNumber) of 2")
            .accessibilityAction(named: name, turn)
    }
}

/// A wear's photo, full screen.
private struct WearPhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let picture: UIImage
    let caption: String

    var body: some View {
        NavigationStack {
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Photo: \(caption)")
                .editorialCanvas()
                .navigationTitle(caption)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
