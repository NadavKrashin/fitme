import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import FitMe

/// A photo of what you're wearing, made ready to send to the stylist chat.
struct ChatPhotoTests {
    /// A wide picture of colored noise, which JPEG can't compress much: 3200 by 2400 pixels, red on its left half and
    /// blue on its right. The noise is the same every run.
    private func noisyPicture() throws -> CGImage {
        let size = CGSize(width: 3200, height: 2400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            // Noise in 4-pixel blocks, so it survives the downscale to 1024 instead of averaging out.
            for y in stride(from: 0, to: 2400, by: 4) {
                for x in stride(from: 0, to: 3200, by: 4) {
                    var noise = UInt64(x) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(y) &* 0xC2B2_AE3D_27D4_EB4F
                    noise ^= noise >> 29
                    noise &*= 0xBF58_476D_1CE4_E5B9
                    noise ^= noise >> 32
                    let strong = 0.5 + CGFloat(noise & 0x7F) / 255, weak = CGFloat(noise >> 8 & 0x7F) / 255
                    let green = CGFloat(noise >> 16 & 0xFF) / 255
                    let isLeft = x < 1600
                    context.cgContext.setFillColor(
                        red: isLeft ? strong : weak, green: green, blue: isLeft ? weak : strong, alpha: 1
                    )
                    context.cgContext.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }.cgImage)
    }

    /// The noisy picture saved as a file whose tag says "turn it right".
    private func sidewaysNoisyPhoto() throws -> Data {
        let picture = try noisyPicture()
        let file = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let turnedRight: [CFString: Any] = [
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            kCGImageDestinationLossyCompressionQuality: 1.0,
        ]
        CGImageDestinationAddImage(destination, picture, turnedRight as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return file as Data
    }

    @Test func aLargeSidewaysPhotoIsSentUprightSmallAndUnderTheCap() async throws {
        let photo = try sidewaysNoisyPhoto()
        // At the quality every other photo uses, this one is over the cap: what's checked is the lower re-encode.
        let firstTry = try ImagePipeline.encode(
            ImagePipeline.orientedImage(from: photo, maxPixels: ChatPhoto.maxPixels),
            as: .jpeg
        )
        try #require(firstTry.count > ChatPhoto.maxBytes)

        let sent = try await ChatPhoto.prepared(photo)

        let image = try #require(UIImage(data: sent))
        #expect(image.imageOrientation == .up)
        #expect(image.size == CGSize(width: 768, height: 1024))
        #expect(sent.starts(with: [0xFF, 0xD8]), "a JPEG")
        #expect(sent.count <= ChatPhoto.maxBytes)
        #expect(try isMoreRedThanBlue(image, at: CGPoint(x: 384, y: 128)))
        #expect(try !isMoreRedThanBlue(image, at: CGPoint(x: 384, y: 896)))
    }

    /// The camera hands over an image, sideways pixels and an orientation, with no file in between.
    @Test func aCameraShotIsSentUprightSmallAndUnderTheCap() async throws {
        let shot = try UIImage(cgImage: noisyPicture(), scale: 1, orientation: .right)

        let sent = try await ChatPhoto.prepared(shot)

        let image = try #require(UIImage(data: sent))
        #expect(image.imageOrientation == .up)
        #expect(image.size == CGSize(width: 768, height: 1024))
        #expect(sent.starts(with: [0xFF, 0xD8]), "a JPEG")
        #expect(sent.count <= ChatPhoto.maxBytes)
        #expect(try isMoreRedThanBlue(image, at: CGPoint(x: 384, y: 128)))
        #expect(try !isMoreRedThanBlue(image, at: CGPoint(x: 384, y: 896)))
    }

    @Test func somethingThatIsNotAPhotoIsRefused() async {
        await #expect(throws: ImagePipelineError.unreadableImage) {
            try await ChatPhoto.prepared(Data("not an image".utf8))
        }
    }
}
