import Foundation

/// A photo of what the user is wearing, made ready to send to the stylist chat: smaller than a wear photo, since it
/// travels with the request and the proxy caps its size.
enum ChatPhoto {
    /// The long edge, in pixels: enough to read colors, fit and proportion.
    static let maxPixels = 1024
    /// Well under the proxy's cap for a chat photo (1,000,000 base64 characters, about 750 KB).
    static let maxBytes = 700_000
    /// Tried in turn until the photo fits: the first is what every other photo is encoded at.
    static let qualities = [0.85, 0.7, 0.55, 0.4, 0.25]

    /// The photo upright, downscaled, as a JPEG under `maxBytes`. Decoding and encoding are slow: off the main actor.
    @concurrent
    static func prepared(_ data: Data) async throws -> Data {
        let image = try ImagePipeline.orientedImage(from: data, maxPixels: maxPixels)
        for quality in qualities {
            let encoded = try ImagePipeline.encode(image, as: .jpeg, quality: quality)
            if encoded.count <= maxBytes {
                return encoded
            }
        }
        throw ImagePipelineError.encodingFailed
    }
}
