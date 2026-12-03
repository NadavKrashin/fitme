import Testing
@testable import FitMe

/// Repairing Apple's subject mask on plain backgrounds, on small synthetic photos.
struct SubjectMaskTests {
    private struct Rect {
        let x: Int, y: Int, width: Int, height: Int
        var color: [UInt8] = []

        func contains(_ px: Int, _ py: Int) -> Bool {
            (x ..< x + width).contains(px) && (y ..< y + height).contains(py)
        }

        func painted(_ color: [UInt8]) -> Rect {
            Rect(x: x, y: y, width: width, height: height, color: color)
        }
    }

    private static let side = 60
    private static let white: [UInt8] = [255, 255, 255]
    private static let olive: [UInt8] = [95, 105, 70]

    /// A photo of `background`, with each rectangle painted its color.
    private func photo(background: [UInt8] = white, _ shapes: [Rect] = []) -> SubjectMask.Bitmap {
        var rgba: [UInt8] = []
        for index in 0 ..< Self.side * Self.side {
            let x = index % Self.side, y = index / Self.side
            rgba += (shapes.last { $0.contains(x, y) }?.color ?? background) + [255]
        }
        return SubjectMask.Bitmap(width: Self.side, height: Self.side, rgba: rgba)
    }

    /// Apple's mask: 1 inside `kept` and outside `bites`, 0 elsewhere.
    private func mask(_ kept: [Rect], minus bites: [Rect] = []) -> [Float] {
        (0 ..< Self.side * Self.side).map { index in
            let x = index % Self.side, y = index / Self.side
            return kept.contains { $0.contains(x, y) } && !bites.contains { $0.contains(x, y) } ? 1 : 0
        }
    }

    private func value(_ mask: [Float], _ x: Int, _ y: Int) -> Float {
        mask[y * Self.side + x]
    }

    @Test func fillsBitesOutOfAnItemOnAPlainBackground() {
        // The fleece: Apple's mask missed a chunk of the sleeve, at the item's edge.
        let item = Rect(x: 10, y: 10, width: 40, height: 40)
        let apple = mask([item], minus: [Rect(x: 40, y: 20, width: 10, height: 10)])

        let repaired = SubjectMask.repaired(apple, photo: photo([item.painted(Self.olive)]))

        #expect(value(repaired, 45, 25) == 1)
        #expect(value(repaired, 20, 20) == 1)
        #expect(value(repaired, 5, 5) == 0)
        #expect(value(repaired, 55, 25) == 0)
    }

    /// A coiled belt, or the gap between a bag's handles: Apple leaves the background inside the loop out, and the
    /// repair must not fill it back in. A bite out of the loop itself is still mended.
    @Test func leavesTheBackgroundInsideALoopOut() {
        let belt = Rect(x: 10, y: 10, width: 40, height: 40)
        let hole = Rect(x: 20, y: 20, width: 20, height: 20)
        let bite = Rect(x: 10, y: 25, width: 6, height: 6)
        let apple = mask([belt], minus: [hole, bite])

        let repaired = SubjectMask.repaired(apple, photo: photo([belt.painted(Self.olive), hole.painted(Self.white)]))

        #expect(value(repaired, 30, 30) == 0, "the inside of the loop")
        #expect(value(repaired, 12, 27) == 1, "the bite")
        #expect(value(repaired, 45, 45) == 1)
    }

    /// A light grey print in the middle of a dark top is fabric, not a hole: it's as pale as a shadow, but no
    /// background shows inside it, so a miss there is still mended (Codex review, 2026-12-03). The shadow that falls
    /// inside a belt's loop, next to real background, stays out.
    @Test func tellsAPalePrintFromTheShadowInsideALoop() {
        let item = Rect(x: 10, y: 10, width: 40, height: 40)
        let print = Rect(x: 20, y: 20, width: 10, height: 10)
        let hole = Rect(x: 34, y: 20, width: 12, height: 20)
        let shadow = Rect(x: 34, y: 20, width: 4, height: 20)
        let grey: [UInt8] = [180, 180, 180]
        let apple = mask([item], minus: [print, hole])

        let repaired = SubjectMask.repaired(apple, photo: photo([
            item.painted(Self.olive), print.painted(grey), hole.painted(Self.white), shadow.painted(grey),
        ]))

        #expect(value(repaired, 25, 25) == 1, "the print")
        #expect(value(repaired, 36, 30) == 0, "the shadow inside the loop")
        #expect(value(repaired, 42, 30) == 0, "the background inside the loop")
    }

    @Test func keepsAWhiteItemOnWhiteWhereAppleFoundIt() {
        let item = Rect(x: 10, y: 10, width: 40, height: 40)

        let repaired = SubjectMask.repaired(mask([item]), photo: photo([item.painted([246, 245, 241])]))

        #expect(value(repaired, 30, 30) == 1)
        #expect(value(repaired, 5, 5) == 0)
    }

    @Test func leavesApplesMaskAloneOnABusyBackground() {
        // Stripes in every color: no plain background to key out.
        let stripes = (0 ..< 6).map { index in
            Rect(
                x: index * 10,
                y: 0,
                width: 10,
                height: Self.side,
                color: [UInt8(40 * index), 200, UInt8(255 - 40 * index)]
            )
        }
        let item = Rect(x: 20, y: 20, width: 20, height: 20)
        let apple = mask([item], minus: [Rect(x: 30, y: 25, width: 10, height: 5)])

        #expect(SubjectMask.repaired(apple, photo: photo(stripes + [item.painted(Self.olive)])) == apple)
    }

    @Test func ignoresMarksThatDontTouchTheItem() {
        // A logo or watermark in the corner of a shop photo.
        let item = Rect(x: 20, y: 20, width: 30, height: 30)
        let logo = Rect(x: 3, y: 3, width: 5, height: 5, color: [20, 20, 20])

        let repaired = SubjectMask.repaired(mask([item]), photo: photo([item.painted(Self.olive), logo]))

        #expect(value(repaired, 5, 5) == 0)
        #expect(value(repaired, 30, 30) == 1)
    }

    @Test func treatsASoftShadowAsBackground() {
        let item = Rect(x: 10, y: 10, width: 40, height: 30)
        let shadow = Rect(x: 12, y: 40, width: 38, height: 6, color: [205, 205, 203])

        let repaired = SubjectMask.repaired(mask([item]), photo: photo([item.painted(Self.olive), shadow]))

        #expect(value(repaired, 30, 43) == 0)
        #expect(value(repaired, 30, 20) == 1)
    }
}
