import PhotosUI
import SwiftUI

/// A photo the user picked: a camera shot arrives as an image, a library photo as a file still to load.
enum PickedPhoto {
    case shot(UIImage)
    case library(PhotosPickerItem)

    /// The photo, prepared the caller's way for each kind (`WearPhoto`, `ChatPhoto`).
    func prepared(
        shot prepareShot: (UIImage) async throws -> Data,
        file prepareFile: (Data) async throws -> Data
    ) async throws -> Data {
        switch self {
        case let .shot(image):
            return try await prepareShot(image)
        case let .library(item):
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw ImagePipelineError.unreadableImage
            }
            return try await prepareFile(data)
        }
    }
}

/// Asks where a photo comes from (the camera, when there is one, or the library) and hands back what was picked.
/// Each caller says in its own words what happens to the photo.
private struct PhotoSource: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let message: String
    let onPick: (PickedPhoto) -> Void
    @State private var isTakingPhoto = false
    @State private var isPickingPhoto = false
    @State private var picked: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(title, isPresented: $isPresented) {
                if CameraPicker.isAvailable {
                    Button("Take a photo") { isTakingPhoto = true }
                }
                Button("Choose from library") { isPickingPhoto = true }
            } message: {
                Text(message)
            }
            .photosPicker(isPresented: $isPickingPhoto, selection: $picked, matching: .images)
            .fullScreenCover(isPresented: $isTakingPhoto) {
                CameraPicker(
                    onPhoto: { onPick(.shot($0)) },
                    onFinish: { isTakingPhoto = false }
                )
                .ignoresSafeArea()
            }
            .onChange(of: picked) {
                guard let item = picked else { return }
                picked = nil
                onPick(.library(item))
            }
    }
}

extension View {
    func photoSource(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        onPick: @escaping (PickedPhoto) -> Void
    ) -> some View {
        modifier(PhotoSource(isPresented: isPresented, title: title, message: message, onPick: onPick))
    }
}
