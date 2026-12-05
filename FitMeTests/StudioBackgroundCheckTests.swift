import Foundation
import Testing
import UIKit
@testable import FitMe

/// A studio photo is cut out of the background it was asked for, and only that one: a cream piece drawn on white
/// instead of gray would lose its highlights to the background, so a drawing on another background is refused.
struct StudioBackgroundCheckTests {
    private static let gray = UIColor(white: 128 / 255, alpha: 1)
    private static let navy = UIColor(red: 0.12, green: 0.16, blue: 0.27, alpha: 1)

    /// A navy piece on `background`, or on two backgrounds split down the middle.
    private func drawing(on left: UIColor, and right: UIColor? = nil) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                left.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                if let right {
                    right.setFill()
                    context.fill(CGRect(x: 200, y: 0, width: 200, height: 400))
                }
                Self.navy.setFill()
                context.fill(CGRect(x: 120, y: 100, width: 160, height: 200))
            }
    }

    private func cutOut(_ drawn: Data, asked background: StudioBackground) async throws -> Data {
        try await ImagePipeline().studioCutout(from: drawn, against: .crop(drawn), background: background)
    }

    @Test func aDrawingOnWhiteWhenGrayWasAskedIsRefused() async {
        await #expect(throws: StudioPhotoError.backgroundChanged) {
            try await cutOut(drawing(on: .white), asked: .lightGray)
        }
    }

    @Test func aDrawingOnGrayWhenWhiteWasAskedIsRefused() async {
        await #expect(throws: StudioPhotoError.backgroundChanged) {
            try await cutOut(drawing(on: Self.gray), asked: .white)
        }
    }

    @Test func aDrawingOnTheBackgroundAskedForIsCutOut() async throws {
        #expect(try await !cutOut(drawing(on: Self.gray), asked: .lightGray).isEmpty)
        #expect(try await !cutOut(drawing(on: .white), asked: .white).isEmpty)
        // Drawn a little lighter than asked: still that gray.
        let lighter = UIColor(white: 140 / 255, alpha: 1)
        #expect(try await !cutOut(drawing(on: lighter), asked: .lightGray).isEmpty)
    }

    /// Codex review: a gray drawn as light as 186 would sit within the cutout's tolerance of the lightest piece put on
    /// gray (about 188), and cutting it out would erase the piece.
    @Test func aGrayDrawnFarTooLightIsRefused() async {
        await #expect(throws: StudioPhotoError.backgroundChanged) {
            try await cutOut(drawing(on: UIColor(white: 186 / 255, alpha: 1)), asked: .lightGray)
        }
    }

    /// Half the border gray and half white: the median may land on either, but too little of the border agrees.
    @Test func aDrawingOnMixedBackgroundsIsRefused() async {
        await #expect(throws: StudioPhotoError.backgroundChanged) {
            try await cutOut(drawing(on: Self.gray, and: .white), asked: .lightGray)
        }
        await #expect(throws: StudioPhotoError.backgroundChanged) {
            try await cutOut(drawing(on: .white, and: Self.gray), asked: .white)
        }
    }
}
