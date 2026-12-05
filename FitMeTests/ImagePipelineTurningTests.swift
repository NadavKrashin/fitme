import Foundation
import Testing
import UIKit
@testable import FitMe

/// Standing a piece upright: the phone version takes tagging's turn, the upload only a half turn.
struct ImagePipelineTurningTests {
    private let wholeBox = ItemBox(x0: 60, y0: 60, x1: 940, y1: 940)

    /// A 120 by 240 indigo piece with its red collar 60 deep at the `collar` edge, in the middle of a white photo.
    private func piece(collarAt collar: CGRectEdge) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let isTall = collar == .minYEdge || collar == .maxYEdge
        let body = isTall
            ? CGRect(x: 140, y: 80, width: 120, height: 240)
            : CGRect(x: 80, y: 140, width: 240, height: 120)
        let (band, _) = body.divided(atDistance: 60, from: collar)
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                UIColor.systemIndigo.setFill()
                context.fill(body)
                UIColor.systemRed.setFill()
                context.fill(band)
            }
    }

    /// Tagging says which way is up: a piece shot upside down (its red collar at the bottom) comes out collar up, in
    /// the phone version and in what's sent to be redrawn. A half turn is the one turn the upload takes: upside down,
    /// Google drew a cropped biker jacket longer, belt closed (round 4).
    @Test func anUpsideDownPieceIsTurnedInThePhoneVersionAndTheUpload() async throws {
        let pipeline = ImagePipeline()

        let cropped = try await pipeline.crop(
            pipeline.process(piece(collarAt: .maxYEdge)),
            to: wholeBox,
            turn: .halfTurn
        )

        let cutout = try ImagePipeline.decode(cropped.cutoutPNG)
        #expect(try isRed(pixel(at: CGPoint(x: 256, y: 70), in: cutout)), "the collar is at the top")
        #expect(try !isRed(pixel(at: CGPoint(x: 256, y: 420), in: cutout)))
        let source = try ImagePipeline.decode(#require(cropped.studioSource))
        let top = CGPoint(x: source.width / 2, y: source.height / 8)
        #expect(try isRed(pixel(at: top, in: source)), "the redraw starts collar up too")
    }

    /// A quarter turn stands the phone version up, but the upload stays as photographed: tagging's quarter turns are
    /// unreliable on crumpled or diagonal pieces (Nadav's striped sweatshirt read 90, 90 and 0; a sideways jacket 90
    /// where 270 stands it up), a wrong one sends the hem where the neck is, and Google stands a sideways piece up by
    /// itself (round 4, 8 of 8 sideways uploads drawn upright).
    @Test func aSidewaysPieceIsTurnedInThePhoneVersionOnly() async throws {
        let pipeline = ImagePipeline()

        // The collar on the left: a quarter turn clockwise puts it at the top.
        let cropped = try await pipeline.crop(
            pipeline.process(piece(collarAt: .minXEdge)),
            to: wholeBox,
            turn: .quarterTurn
        )

        let cutout = try ImagePipeline.decode(cropped.cutoutPNG)
        #expect(try isRed(pixel(at: CGPoint(x: 256, y: 70), in: cutout)), "the phone version stands collar up")
        let source = try ImagePipeline.decode(#require(cropped.studioSource))
        let left = CGPoint(x: source.width / 8, y: source.height / 2)
        #expect(try isRed(pixel(at: left, in: source)), "the collar is where it was photographed")
        #expect(try !isRed(pixel(at: CGPoint(x: source.width / 2, y: source.height / 8), in: source)))
    }

    private func isRed(_ pixel: [UInt8]) -> Bool {
        pixel[0] > 180 && pixel[1] < 110 && pixel[2] < 110
    }
}
