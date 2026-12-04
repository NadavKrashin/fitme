import UIKit
import UniformTypeIdentifiers

/// A photo of the person in an outfit, made ready to keep with the wear.
enum WearPhoto {
    /// The long edge, in pixels: sharp full screen on a phone, and a fraction of a camera photo's size.
    static let maxPixels = 1600

    /// The photo upright, downscaled, as a JPEG. Decoding and encoding are slow: off the main actor.
    @concurrent
    static func prepared(_ data: Data) async throws -> Data {
        let image = try ImagePipeline.orientedImage(from: data, maxPixels: maxPixels)
        return try ImagePipeline.encode(image, as: .jpeg)
    }

    /// The same for a photo straight from the camera, which arrives as an image: drawn upright at the kept size and
    /// encoded once, off the main actor, where encoding it full size first would stall the camera closing.
    @concurrent
    static func prepared(_ image: UIImage) async throws -> Data {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longEdge = max(pixels.width, pixels.height)
        guard longEdge > 0 else { throw ImagePipelineError.unreadableImage }
        let scale = min(1, CGFloat(maxPixels) / longEdge)
        let size = CGSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
