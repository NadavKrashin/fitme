import SwiftUI
import UIKit

/// The system camera for one photo, with its own front and back switch and "Use Photo" step: what a mirror shot or
/// a selfie needs. Adding clothes uses FitMe's own camera, which shoots many in a row.
struct CameraPicker: UIViewControllerRepresentable {
    /// Called with the photo once it's taken and accepted.
    let onPhoto: (UIImage) -> Void
    /// Called when the camera is done with, a photo taken or not: the presenter closes it.
    let onFinish: () -> Void

    /// False in the Simulator, which has no camera.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPhoto: onPhoto, onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onPhoto: (UIImage) -> Void
        private let onFinish: () -> Void

        init(onPhoto: @escaping (UIImage) -> Void, onFinish: @escaping () -> Void) {
            self.onPhoto = onPhoto
            self.onFinish = onFinish
        }

        func imagePickerController(
            _: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onPhoto(image)
            }
            onFinish()
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onFinish()
        }
    }
}
