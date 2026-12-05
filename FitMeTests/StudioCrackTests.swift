import Foundation
import Testing
import UIKit
@testable import FitMe

/// A light piece's own creases, zips and collar edge can be as light as the background it's drawn on, and keying cuts
/// them out as thin cracks. A crack is thin; a real gap (between an arm and the body, inside a handle) is wide. A
/// studio cutout's mask is closed so the cracks fill and the gaps stay.
struct StudioCrackTests {
    private static let side = 200
    private static let radius = 6

    private struct Rect {
        let x: Int, y: Int, width: Int, height: Int

        func contains(_ px: Int, _ py: Int) -> Bool {
            (x ..< x + width).contains(px) && (y ..< y + height).contains(py)
        }
    }

    /// 255 inside `kept` and outside `cut`, 0 elsewhere.
    private func mask(_ kept: [Rect], minus cut: [Rect] = []) -> [UInt8] {
        (0 ..< Self.side * Self.side).map { index in
            let x = index % Self.side, y = index / Self.side
            return kept.contains { $0.contains(x, y) } && !cut.contains { $0.contains(x, y) } ? 255 : 0
        }
    }

    private func closed(_ mask: [UInt8]) -> [UInt8] {
        SubjectMask.closed(mask, width: Self.side, height: Self.side, radius: Self.radius)
    }

    private func at(_ mask: [UInt8], _ x: Int, _ y: Int) -> UInt8 {
        mask[y * Self.side + x]
    }

    @Test func aThinCrackInsideThePieceIsFilled() {
        let body = Rect(x: 40, y: 40, width: 120, height: 120)
        let crack = Rect(x: 98, y: 70, width: 4, height: 60)

        let result = closed(mask([body], minus: [crack]))

        #expect(at(result, 99, 100) == 255)
        #expect(at(result, 100, 75) == 255)
    }

    @Test func aThinCrackReachingTheOutlineIsFilled() {
        let body = Rect(x: 40, y: 40, width: 120, height: 120)
        let crack = Rect(x: 40, y: 98, width: 70, height: 4)

        let result = closed(mask([body], minus: [crack]))

        #expect(at(result, 41, 99) == 255, "at the outline")
        #expect(at(result, 80, 100) == 255)
    }

    @Test func aWideGapBetweenASleeveAndTheBodyStays() {
        let sleeve = Rect(x: 20, y: 40, width: 30, height: 120)
        let body = Rect(x: 80, y: 40, width: 100, height: 120)

        let result = closed(mask([sleeve, body]))

        #expect(at(result, 65, 100) == 0)
        #expect(at(result, 52, 100) == 0)
        #expect(at(result, 78, 100) == 0)
    }

    @Test func aHandlesHoleStays() {
        let handle = Rect(x: 50, y: 50, width: 100, height: 100)
        let hole = Rect(x: 80, y: 80, width: 40, height: 40)

        let result = closed(mask([handle], minus: [hole]))

        #expect(at(result, 100, 100) == 0)
        #expect(at(result, 82, 82) == 0, "the hole keeps its corners, within the radius")
        #expect(at(result, 100, 65) == 255)
    }

    @Test func aPlainPieceKeepsItsOutline() {
        let piece = mask([Rect(x: 37, y: 52, width: 101, height: 77)])
        #expect(closed(piece) == piece)
        // And at the edges of the drawing: nothing is taken from a piece that touches them.
        let touching = mask([Rect(x: 0, y: 0, width: 80, height: Self.side)])
        #expect(closed(touching) == touching)
    }

    /// Codex review: a 10 px slit in a buckle that Vision rightly left out stays out. Vision doesn't cut creases
    /// out by color, and repair only adds, so its masks aren't closed; only the standalone keying's are.
    @Test func aSlitVisionLeftOutStaysOpen() {
        let piece = Rect(x: 300, y: 300, width: 400, height: 400)
        let slit = Rect(x: 495, y: 400, width: 10, height: 200)
        let drawing = studioBitmap(piece: piece, slit: slit)
        let vision = (0 ..< Self.studioSide * Self.studioSide).map { index -> UInt8 in
            let x = index % Self.studioSide, y = index / Self.studioSide
            return piece.contains(x, y) && !slit.contains(x, y) ? 255 : 0
        }

        let lifted = ImagePipeline.instances(
            vision: [vision],
            bitmap: drawing,
            fallback: .studio
        )
        let alpha = lifted.union

        #expect(alpha[500 * Self.studioSide + 500] == 0, "the slit")
        #expect(alpha[500 * Self.studioSide + 400] == 1)
    }

    /// The same drawing without Vision, with a crease cut out by the standalone keying for its color: closed.
    @Test func theStandaloneKeyingsCracksAreClosed() {
        let drawing = studioBitmap(
            piece: Rect(x: 300, y: 300, width: 400, height: 400),
            slit: Rect(x: 498, y: 400, width: 4, height: 200)
        )

        let lifted = ImagePipeline.instances(vision: [], bitmap: drawing, fallback: .studio)
        let alpha = lifted.union

        #expect(alpha[500 * Self.studioSide + 499] == 1, "the crease")
    }

    /// Codex review: a crease that cuts a small part off completely (a cuff, under the 0.5% a part must cover) left
    /// it a speck of its own, dropped before the cracks were closed. The keyed piece is closed first; the cuff stays.
    @Test func aCuffCutOffByACreaseStaysWithThePiece() {
        let body = Rect(x: 300, y: 300, width: 400, height: 400)
        let cuff = Rect(x: 704, y: 500, width: 60, height: 60)
        let drawing = studioBitmap(pieces: [body, cuff])

        let lifted = ImagePipeline.instances(vision: [], bitmap: drawing, fallback: .studio)
        let union = lifted.union

        #expect(union[530 * Self.studioSide + 734] == 1, "the cuff")
        #expect(union[530 * Self.studioSide + 701] == 1, "the crease joining it")
        #expect(union[530 * Self.studioSide + 770] == 0, "nothing past the cuff")
    }

    private static let studioSide = 1024

    /// A studio drawing: cream pieces on white, the gaps between them the background's color.
    private func studioBitmap(pieces: [Rect]) -> SubjectMask.Bitmap {
        var rgba = [UInt8](repeating: 255, count: Self.studioSide * Self.studioSide * 4)
        for piece in pieces {
            for y in piece.y ..< piece.y + piece.height {
                for x in piece.x ..< piece.x + piece.width {
                    let offset = (y * Self.studioSide + x) * 4
                    (rgba[offset], rgba[offset + 1], rgba[offset + 2]) = (200, 190, 170)
                }
            }
        }
        return SubjectMask.Bitmap(width: Self.studioSide, height: Self.studioSide, rgba: rgba)
    }

    /// A studio drawing: a cream piece on white with a slit or crease of the background's color.
    private func studioBitmap(piece: Rect, slit: Rect) -> SubjectMask.Bitmap {
        var rgba = [UInt8](repeating: 255, count: Self.studioSide * Self.studioSide * 4)
        for y in piece.y ..< piece.y + piece.height {
            for x in piece.x ..< piece.x + piece.width where !slit.contains(x, y) {
                let offset = (y * Self.studioSide + x) * 4
                (rgba[offset], rgba[offset + 1], rgba[offset + 2]) = (200, 190, 170)
            }
        }
        return SubjectMask.Bitmap(width: Self.studioSide, height: Self.studioSide, rgba: rgba)
    }

    @Test func theRadiusIsAboutSixPixelsOnAStudioDrawing() {
        #expect(SubjectMask.crackRadius(width: 1024, height: 1024) == 6)
        #expect(SubjectMask.crackRadius(width: 100, height: 60) >= 1)
    }

    // MARK: A studio drawing

    /// A cream piece on the gray it's drawn on, with a crease as gray as the background running in from its edge.
    private func creasedDrawing() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let gray = UIColor(white: 128 / 255, alpha: 1)
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                gray.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
                UIColor(red: 0.9, green: 0.88, blue: 0.84, alpha: 1).setFill()
                context.fill(CGRect(x: 262, y: 212, width: 500, height: 600))
                gray.setFill()
                context.fill(CGRect(x: 262, y: 500, width: 300, height: 4))
            }
    }

    @Test func aStudioCutoutHasNoCracks() async throws {
        let drawing = creasedDrawing()

        let cutout = try await ImagePipeline().studioCutout(
            from: drawing,
            against: .crop(drawing),
            background: .lightGray
        )

        let image = try ImagePipeline.decode(cutout)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // Inside the piece's visible bounds (a little in from them), nothing is transparent.
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
        for y in 0 ..< image.height {
            for x in 0 ..< image.width where bytes[(y * image.width + x) * 4 + 3] > 127 {
                (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
            }
        }
        var holes = 0
        for y in minY + 3 ..< maxY - 3 {
            for x in minX + 3 ..< maxX - 3 where bytes[(y * image.width + x) * 4 + 3] < 128 {
                holes += 1
            }
        }
        #expect(holes == 0, "\(holes) transparent pixels inside the piece")
    }
}
