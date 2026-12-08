import SwiftUI
import UIKit

/// The system share sheet for a file. `onFinish` runs once it closes, whether something was shared or not.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
