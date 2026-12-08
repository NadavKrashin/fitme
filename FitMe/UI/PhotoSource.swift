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
    /// Nil picks one photo from the library; a number lets the library pick up to that many at once. The camera
    /// takes one either way.
    let libraryLimit: Int?
    let onPick: ([PickedPhoto]) -> Void
    @State private var isTakingPhoto = false
    @State private var isPickingPhoto = false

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
            .modifier(LibraryPicker(isPresented: $isPickingPhoto, limit: libraryLimit) {
                onPick($0.map(PickedPhoto.library))
            })
            .fullScreenCover(isPresented: $isTakingPhoto) {
                CameraPicker(
                    onPhoto: { onPick([.shot($0)]) },
                    onFinish: { isTakingPhoto = false }
                )
                .ignoresSafeArea()
            }
    }
}

/// The library picker: for one photo, or for several in the order they were tapped. Which one is fixed for a
/// caller (`limit` nil or not), so the view it's attached to keeps its identity when the number left changes.
private struct LibraryPicker: ViewModifier {
    @Binding var isPresented: Bool
    let limit: Int?
    let onPick: ([PhotosPickerItem]) -> Void
    @State private var picked: PhotosPickerItem?
    @State private var pickedSeveral: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        if let limit {
            content
                // At least one: a limit of 0 would let the picker take any number.
                .photosPicker(
                    isPresented: $isPresented,
                    selection: $pickedSeveral,
                    maxSelectionCount: max(1, limit),
                    selectionBehavior: .ordered,
                    matching: .images
                )
                .onChange(of: pickedSeveral) {
                    guard !pickedSeveral.isEmpty else { return }
                    let items = pickedSeveral
                    pickedSeveral = []
                    onPick(items)
                }
        } else {
            content
                .photosPicker(isPresented: $isPresented, selection: $picked, matching: .images)
                .onChange(of: picked) {
                    guard let item = picked else { return }
                    picked = nil
                    onPick([item])
                }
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
        modifier(PhotoSource(
            isPresented: isPresented,
            title: title,
            message: message,
            libraryLimit: nil,
            onPick: { $0.forEach(onPick) }
        ))
    }

    /// The same, picking up to `limit` photos from the library at once, handed back in the order they were tapped.
    func photoSource(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        upTo limit: Int,
        onPick: @escaping ([PickedPhoto]) -> Void
    ) -> some View {
        modifier(PhotoSource(
            isPresented: isPresented,
            title: title,
            message: message,
            libraryLimit: limit,
            onPick: onPick
        ))
    }
}
