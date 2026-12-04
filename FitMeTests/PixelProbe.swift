import Testing
import UIKit

/// Whether the pixel at this point of an image is more red than blue. The 1×1 buffer is drawn into while it's alive:
/// a pointer from `&array` passed to `CGContext(data:)` is only valid for that call, not for the later draw.
func isMoreRedThanBlue(_ image: UIImage, at point: CGPoint) throws -> Bool {
    let pixel = try #require(image.cgImage?.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))))
    var rgba = [UInt8](repeating: 0, count: 4)
    let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return true
    }
    try #require(drawn)
    return rgba[0] > rgba[2]
}
