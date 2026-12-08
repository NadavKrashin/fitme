import SwiftUI

/// A photo of the user, full screen: a wear's, or those sent with one stylist chat message, swiped between.
struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let pictures: [UIImage]
    let caption: String
    /// The picture in view, by its place in `pictures`.
    @State private var selection: Int

    init(picture: UIImage, caption: String) {
        self.init(pictures: [picture], showing: 0, caption: caption)
    }

    init(pictures: [UIImage], showing index: Int, caption: String) {
        self.pictures = pictures
        self.caption = caption
        _selection = State(initialValue: index)
    }

    /// "Your photo 2 of 3" with several, the caption alone with one.
    private var title: String {
        pictures.count > 1 ? "\(caption) \(selection + 1) of \(pictures.count)" : caption
    }

    var body: some View {
        NavigationStack {
            Group {
                if pictures.count > 1 {
                    TabView(selection: $selection) {
                        ForEach(Array(pictures.enumerated()), id: \.offset) { index, picture in
                            fitted(picture, label: "\(caption) \(index + 1) of \(pictures.count)")
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    // The dots are white: on the light canvas they need their backing to be seen.
                    .indexViewStyle(.page(backgroundDisplayMode: .always))
                } else if let picture = pictures.first {
                    fitted(picture, label: caption)
                }
            }
            .editorialCanvas()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func fitted(_ picture: UIImage, label: String) -> some View {
        Image(uiImage: picture)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Photo: \(label)")
    }
}
