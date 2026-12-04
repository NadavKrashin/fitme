import SwiftUI

/// A photo of the user, full screen: a wear's, or one sent in the stylist chat.
struct PhotoViewer: View {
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
