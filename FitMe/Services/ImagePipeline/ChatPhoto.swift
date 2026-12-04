import UIKit

/// A photo of what the user is wearing, made ready to send to the stylist chat: smaller than a wear photo, since it
/// travels with the request and the proxy caps its size.
enum ChatPhoto {
    /// The long edge, in pixels: enough to read colors, fit and proportion.
    static let maxPixels = 1024
    /// Well under the proxy's cap for a chat photo (1,000,000 base64 characters, about 750 KB).
    static let maxBytes = 700_000
    /// Tried in turn until the photo fits: the first is what every other photo is encoded at.
    static let qualities = [0.85, 0.7, 0.55, 0.4, 0.25]

    /// A library photo upright, downscaled, as a JPEG under `maxBytes`. Decoding and encoding are slow: off the main
    /// actor.
    @concurrent
    static func prepared(_ data: Data) async throws -> Data {
        let image = try ImagePipeline.orientedImage(from: data, maxPixels: maxPixels)
        return try fitted { try ImagePipeline.encode(image, as: .jpeg, quality: $0) }
    }

    /// The same for a photo straight from the camera, which arrives as an image: drawn upright at the sent size,
    /// as `WearPhoto` does, then encoded until it fits.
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
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let drawn = upright.cgImage else { throw ImagePipelineError.unreadableImage }
        return try fitted { try ImagePipeline.encode(drawn, as: .jpeg, quality: $0) }
    }

    /// The first encoding, from the best quality down, that is no larger than `maxBytes`.
    private static func fitted(_ encode: (Double) throws -> Data) throws -> Data {
        for quality in qualities {
            let encoded = try encode(quality)
            if encoded.count <= maxBytes {
                return encoded
            }
        }
        throw ImagePipelineError.encodingFailed
    }
}
