#if STAGING
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Studio photos for screenshots and trying the flow in the Simulator, with no network: the photo the piece would be
/// drawn from, mirrored so the switch between the studio photo and the phone's shows a difference, and judged the same
/// piece. Every second drawing fails, so "Make a studio photo" can be tried too.
actor ScreenshotStudio: StudioRendering {
    private var calls = 0

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        defer { calls += 1 }
        guard calls.isMultiple(of: 2) else { throw ClaudeError.api(status: 502, type: "api_error", message: nil) }
        return try StudioDrawing(image: Self.mirrored(request.sourceJPEG), verdict: .same)
    }

    private static func mirrored(_ jpeg: Data) throws -> Data {
        let image = try ImagePipeline.decode(jpeg)
        let data = NSMutableData()
        guard let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: image.width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ImagePipelineError.encodingFailed }
        context.translateBy(x: Double(image.width), y: 0)
        context.scaleBy(x: -1, y: 1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flipped = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        CGImageDestinationAddImage(destination, flipped, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImagePipelineError.encodingFailed }
        return data as Data
    }
}
#endif
