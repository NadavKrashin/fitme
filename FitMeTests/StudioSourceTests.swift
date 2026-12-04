import Foundation
import Testing
import UIKit
@testable import FitMe

/// What's sent to be redrawn is the tagger's box itself: the phone's version keeps a margin around it so a tight box
/// never clips the piece, but that margin isn't uploaded.
struct StudioSourceTests {
    private static let side = 400

    /// `drawing` on a 400 x 400 photo.
    private func photo(_ drawing: (UIGraphicsImageRendererContext) -> Void) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: Self.side, height: Self.side), format: format)
            .jpegData(withCompressionQuality: 0.95, actions: drawing)
    }

    /// The tagger's box around `rect` (in the photo's pixels).
    private func box(around rect: CGRect, in frame: CGRect) -> ItemBox {
        ItemBox(
            x0: Int(((rect.minX - frame.minX) / frame.width * 1000).rounded()),
            y0: Int(((rect.minY - frame.minY) / frame.height * 1000).rounded()),
            x1: Int(((rect.maxX - frame.minX) / frame.width * 1000).rounded()),
            y1: Int(((rect.maxY - frame.minY) / frame.height * 1000).rounded())
        )
    }

    private func pixels(of image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test func aCroppedSourceIsTheBoxWithoutTheMargin() async throws {
        // A busy background: nothing is lifted, so the source is the photo cropped to the box.
        let busy = photo { context in
            for index in 0 ..< 10 {
                UIColor(hue: Double(index) / 10, saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
                context.fill(CGRect(x: index * 40, y: 0, width: 40, height: 400))
            }
        }
        let pipeline = ImagePipeline()
        let processed = try await pipeline.process(busy)
        let reading = try #require(processed.reading)
        let tagged = ItemBox(x0: 250, y0: 200, x1: 750, y1: 800)

        let cropped = try await pipeline.crop(processed, to: tagged, turn: .upright)

        let source = try ImagePipeline.decode(#require(cropped.studioSource))
        let tight = reading.photoRect(for: tagged, margin: 0)
        #expect(cropped.studioSourceIsCrop)
        #expect(
            source.width == Int(tight.width) && source.height == Int(tight.height),
            "sent \(source.width) x \(source.height), the box is \(tight.width) x \(tight.height)"
        )
    }

    @Test func aCutOutSourceStopsAtTheBox() async throws {
        // A tall bar; the tagger's box takes its top 170 pixels. The margin would add 12 more.
        let bar = CGRect(x: 150, y: 50, width: 100, height: 300)
        let pipeline = ImagePipeline()
        let processed = try await pipeline.process(photo { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
            UIColor.systemIndigo.setFill()
            context.fill(bar)
        })
        let reading = try #require(processed.reading)
        let tagged = box(around: CGRect(x: 150, y: 50, width: 100, height: 170), in: reading.taggingFrame)

        let cropped = try await pipeline.crop(processed, to: tagged, turn: .upright)

        #expect(!cropped.studioSourceIsCrop)
        let source = try ImagePipeline.decode(#require(cropped.studioSource))
        let bytes = try pixels(of: source)
        // The bar's extent in the squared source: dark pixels, against a light background.
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
        for y in 0 ..< source.height {
            for x in 0 ..< source.width where Int(bytes[(y * source.width + x) * 4]) < 120 {
                (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
            }
        }
        let ratio = Double(maxY - minY + 1) / Double(maxX - minX + 1)
        // The box: 170 / 100. With the margin: 182 / 100.
        #expect(abs(ratio - 1.7) < 0.06, "the sent bar is \(ratio) times as tall as wide")
    }
}
