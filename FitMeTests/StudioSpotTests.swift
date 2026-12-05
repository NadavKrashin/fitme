import Testing
@testable import FitMe

/// Pale spots in a drawn piece (acid-wash jeans on gray) key as background; the closing squared them into holes. A
/// hole is filled unless it shows the drawing's flat background itself, as a real opening does.
struct StudioSpotTests {
    private static let side = 1024
    private static let background: UInt8 = 128

    private struct Rect {
        let x: Int, y: Int, width: Int, height: Int

        func contains(_ px: Int, _ py: Int) -> Bool {
            (x ..< x + width).contains(px) && (y ..< y + height).contains(py)
        }
    }

    private enum Fill {
        /// The piece: dark gray denim.
        case piece
        /// Pale texture near the background's gray, 10 levels either side of it in a fine checker: keyed as
        /// background, but not the background.
        case spot
        /// The background's own gray.
        case opening
    }

    private static let piece = Rect(x: 262, y: 212, width: 500, height: 600)

    /// A drawing on gray: the piece, with `marks` painted over it in order.
    private func drawing(_ marks: [(Rect, Fill)]) -> SubjectMask.Bitmap {
        var rgba = [UInt8](repeating: Self.background, count: Self.side * Self.side * 4)
        for y in 0 ..< Self.side {
            for x in 0 ..< Self.side {
                let fill = marks.last { $0.0.contains(x, y) }?.1 ?? (Self.piece.contains(x, y) ? .piece : .opening)
                let level: UInt8 = switch fill {
                case .piece: 70
                case .spot: (x + y).isMultiple(of: 2) ? Self.background - 10 : Self.background + 10
                case .opening: Self.background
                }
                let offset = (y * Self.side + x) * 4
                (rgba[offset], rgba[offset + 1], rgba[offset + 2], rgba[offset + 3]) = (level, level, level, 255)
            }
        }
        return SubjectMask.Bitmap(width: Self.side, height: Self.side, rgba: rgba)
    }

    private func isKept(_ drawing: SubjectMask.Bitmap, _ x: Int, _ y: Int) -> Bool {
        ImagePipeline.instances(vision: [], bitmap: drawing, fallback: .studio).union[y * Self.side + x] > 0.5
    }

    @Test func aPaleSpotInsideThePieceIsKept() {
        let spot = Rect(x: 400, y: 400, width: 40, height: 40)

        #expect(isKept(drawing([(spot, .spot)]), 420, 420))
    }

    /// As on the jeans: the spot joins the background through a thin path of pale texture to the piece's edge, which
    /// the closing cuts.
    @Test func aPaleSpotLinkedToTheEdgeByAPalePathIsKept() {
        let spot = Rect(x: 300, y: 400, width: 40, height: 40)
        let path = Rect(x: 262, y: 418, width: 40, height: 3)

        let drawn = drawing([(spot, .spot), (path, .spot)])

        #expect(isKept(drawn, 320, 420))
    }

    @Test func aRealOpeningStaysOpen() {
        let opening = Rect(x: 480, y: 480, width: 60, height: 60)

        #expect(!isKept(drawing([(opening, .opening)]), 510, 510))
    }

    /// A buckle's opening is about 0.05% of a 1024 drawing (a biker belt's), a bag handle's gap 0.15 to 0.3%: what
    /// decides is the background showing through it, not its size. A 30 by 30 opening (0.09%) stays open.
    @Test func aBuckleOpeningStaysOpen() {
        let buckle = Rect(x: 500, y: 600, width: 30, height: 30)

        #expect(!isKept(drawing([(buckle, .opening)]), 515, 615))
    }

    @Test func aGapOpenToTheBackgroundIsUnaffected() {
        let notch = Rect(x: 262, y: 300, width: 120, height: 60)
        let paleNotch = Rect(x: 642, y: 500, width: 120, height: 60)

        let drawn = drawing([(notch, .opening), (paleNotch, .spot)])

        #expect(!isKept(drawn, 300, 330))
        #expect(!isKept(drawn, 720, 530))
        #expect(isKept(drawn, 500, 330))
    }
}
