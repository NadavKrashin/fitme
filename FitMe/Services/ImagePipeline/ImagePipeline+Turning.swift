import CoreGraphics
import Foundation

/// Standing a piece upright: the quarter turn tagging says it needs, and the small lean of a crooked photo; and the
/// photo cropped to the piece, turned the same way.
extension ImagePipeline {
    /// The image turned clockwise by `turn`.
    static func turned(_ image: CGImage, by turn: QuarterTurn) throws -> CGImage {
        guard turn != .upright else { return image }
        let quarters = turn.rawValue / 90
        let (width, height) = quarters.isMultiple(of: 2) ? (image.width, image.height) : (image.height, image.width)
        guard let context = rgbaContext(width: width, height: height) else { throw ImagePipelineError.encodingFailed }
        context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        // Core Graphics' y points up, so clockwise on screen is a negative angle.
        context.rotate(by: -Double(quarters) * .pi / 2)
        context.draw(image, in: CGRect(
            x: -Double(image.width) / 2,
            y: -Double(image.height) / 2,
            width: Double(image.width),
            height: Double(image.height)
        ))
        guard let result = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        return result
    }

    /// The cutout turned back by its clockwise lean, `degrees`, and trimmed to what's visible.
    static func straightened(_ image: CGImage, by degrees: Double) throws -> CGImage {
        let radians = degrees * .pi / 180
        let (width, height) = (Double(image.width), Double(image.height))
        let turnedWidth = Int((abs(width * cos(radians)) + abs(height * sin(radians))).rounded(.up))
        let turnedHeight = Int((abs(width * sin(radians)) + abs(height * cos(radians))).rounded(.up))
        guard let context = rgbaContext(width: turnedWidth, height: turnedHeight) else {
            throw ImagePipelineError.encodingFailed
        }
        context.interpolationQuality = .high
        context.translateBy(x: Double(turnedWidth) / 2, y: Double(turnedHeight) / 2)
        // Core Graphics' y points up, so a positive angle turns counterclockwise on screen: against the lean.
        context.rotate(by: radians)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        guard let turned = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        return trimmed(turned, in: context)
    }

    /// `image`, drawn in `context`, cropped to its visible pixels.
    private static func trimmed(_ image: CGImage, in context: CGContext) -> CGImage {
        guard let data = context.data else { return image }
        let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * context.height)
        let threshold = UInt8(SubjectMask.visibleAlpha * 255)
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
        for y in 0 ..< context.height {
            for x in 0 ..< context.width where bytes[y * context.bytesPerRow + x * 4 + 3] > threshold {
                (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
            }
        }
        guard maxX >= 0 else { return image }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return image.cropping(to: bounds) ?? image
    }

    /// The corrected photo cropped to the piece's box and turned upright, at most `studioSide` on its long side.
    static func photoCrop(of photo: CGImage, to box: CGRect, turn: QuarterTurn) throws -> Data {
        guard let cropped = photo.cropping(to: box) else { throw ImagePipelineError.encodingFailed }
        let region = try turned(cropped, by: turn)
        let scale = min(1, Double(studioSide) / Double(max(region.width, region.height)))
        guard scale < 1 else { return try encode(region, as: .jpeg) }
        let (width, height) = (Int(Double(region.width) * scale), Int(Double(region.height) * scale))
        guard let context = rgbaContext(width: width, height: height) else { throw ImagePipelineError.encodingFailed }
        context.interpolationQuality = .high
        context.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        return try encode(scaled, as: .jpeg)
    }

    /// An sRGB canvas with alpha, drawn on from the bottom left.
    static func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
