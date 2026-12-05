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

    /// Apple's mask: 255 inside `kept` and outside `bites`, 0 elsewhere.
    private func mask(_ kept: [Rect], minus bites: [Rect] = []) -> [UInt8] {
        (0 ..< Self.side * Self.side).map { index in
            let x = index % Self.side, y = index / Self.side
            return kept.contains { $0.contains(x, y) } && !bites.contains { $0.contains(x, y) } ? 255 : 0
        }
    }

    /// 1 where the mask has the item, 0 where it doesn't.
    private func value(_ mask: [UInt8], _ x: Int, _ y: Int) -> Float {
        Float(mask[y * Self.side + x]) / 255
    }

    @Test func fillsBitesOutOfAnItemOnAPlainBackground() {
        // The fleece: Apple's mask missed a chunk of the sleeve, at the item's edge.
        let item = Rect(x: 10, y: 10, width: 40, height: 40)
        let apple = mask([item], minus: [Rect(x: 40, y: 20, width: 10, height: 10)])

        let repaired = SubjectMask.repaired(apple, photo: photo([item.painted(Self.olive)]), keying: .photo)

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

        let repaired = SubjectMask.repaired(
            apple,
            photo: photo([belt.painted(Self.olive), hole.painted(Self.white)]),
            keying: .photo
        )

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
        ]), keying: .photo)

        #expect(value(repaired, 25, 25) == 1, "the print")
        #expect(value(repaired, 36, 30) == 0, "the shadow inside the loop")
        #expect(value(repaired, 42, 30) == 0, "the background inside the loop")
    }

    /// Codex review: a studio drawing's buckle whose opening shows only shaded background (#DFDFDF on white, 32 below
    /// it), which Vision rightly left open. The repair keeps it open: no pixel in it may be within the studio
    /// tolerance of white, but it's within the photo keying's.
    @Test func aBuckleOpeningOfShadedBackgroundStaysOpen() {
        let buckle = Rect(x: 10, y: 10, width: 40, height: 40)
        let opening = Rect(x: 22, y: 22, width: 16, height: 16)
        let drawn = photo([buckle.painted(Self.olive), opening.painted([223, 223, 223])])

        let repaired = ImagePipeline.instances(
            vision: [mask([buckle], minus: [opening])],
            bitmap: drawn,
            fallback: .studio
        )

        #expect(value(repaired.masks[0], 30, 30) == 0)
        #expect(value(repaired.masks[0], 15, 30) == 1)
    }

    /// Codex review: a studio drawing's soft cast shadow (#D7D7D7 on white) touching the piece, which Vision rightly
    /// left out, isn't added back by the repair.
    @Test func aStudioDrawingsCastShadowIsNotAddedToVisionsMask() {
        let item = Rect(x: 10, y: 10, width: 30, height: 40)
        let shadow = Rect(x: 40, y: 14, width: 8, height: 36)
        let drawn = photo([item.painted(Self.olive), shadow.painted([215, 215, 215])])

        let repaired = ImagePipeline.instances(
            vision: [mask([item])],
            bitmap: drawn,
            fallback: .studio
        )

        #expect(value(repaired.masks[0], 44, 30) == 0)
        #expect(value(repaired.masks[0], 20, 30) == 1)
    }

    @Test func keepsAWhiteItemOnWhiteWhereAppleFoundIt() {
        let item = Rect(x: 10, y: 10, width: 40, height: 40)

        let repaired = SubjectMask.repaired(mask([item]), photo: photo([item.painted([246, 245, 241])]), keying: .photo)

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

        #expect(SubjectMask
            .repaired(apple, photo: photo(stripes + [item.painted(Self.olive)]), keying: .photo) == apple)
    }

    @Test func ignoresMarksThatDontTouchTheItem() {
        // A logo or watermark in the corner of a shop photo.
        let item = Rect(x: 20, y: 20, width: 30, height: 30)
        let logo = Rect(x: 3, y: 3, width: 5, height: 5, color: [20, 20, 20])

        let repaired = SubjectMask.repaired(
            mask([item]),
            photo: photo([item.painted(Self.olive), logo]),
            keying: .photo
        )

        #expect(value(repaired, 5, 5) == 0)
        #expect(value(repaired, 30, 30) == 1)
    }

    @Test func treatsASoftShadowAsBackground() {
        let item = Rect(x: 10, y: 10, width: 40, height: 30)
        let shadow = Rect(x: 12, y: 40, width: 38, height: 6, color: [205, 205, 203])

        let repaired = SubjectMask.repaired(
            mask([item]),
            photo: photo([item.painted(Self.olive), shadow]),
            keying: .photo
        )

        #expect(value(repaired, 30, 43) == 0)
        #expect(value(repaired, 30, 20) == 1)
    }

    // MARK: Standalone (no Vision): a studio photo on its plain background

    private static let studioGray: [UInt8] = [128, 128, 128]

    private func covers(_ part: [UInt8], _ x: Int, _ y: Int) -> Bool {
        part[y * Self.side + x] == 255
    }

    /// A white or very light piece is drawn on gray so it can be cut out again.
    @Test(arguments: [[UInt8]([250, 250, 248]), [226, 226, 224], [206, 206, 206], [188, 188, 188]])
    func aWhiteOrPaleGrayPieceComesOffLightGray(piece: [UInt8]) throws {
        let item = Rect(x: 12, y: 10, width: 36, height: 40)
        let parts = SubjectMask.parts(
            onPlainBackground: photo(background: Self.studioGray, [item.painted(piece)]),
            keying: .studio
        )

        let found = try #require(parts.first)
        #expect(parts.count == 1)
        #expect(covers(found, 30, 30))
        #expect(covers(found, 12, 10))
        #expect(!covers(found, 5, 5))
        #expect(!covers(found, 55, 30))
    }

    /// On white, a light gray piece isn't taken for a shadow.
    @Test func aLightGrayPieceOnWhiteIsKept() throws {
        let item = Rect(x: 12, y: 10, width: 36, height: 40)
        let parts = SubjectMask.parts(onPlainBackground: photo([item.painted([196, 196, 196])]), keying: .studio)
        #expect(try covers(#require(parts.first), 30, 30))
    }

    @Test func eachShoeOfAPairIsAPartAndSpecksAreNot() {
        let left = Rect(x: 5, y: 20, width: 22, height: 15)
        let right = Rect(x: 33, y: 20, width: 22, height: 15)
        let speck = Rect(x: 50, y: 50, width: 2, height: 2)
        let parts = SubjectMask.parts(
            onPlainBackground: photo([left.painted(Self.olive), right.painted(Self.olive), speck.painted(Self.olive)]),
            keying: .studio
        )
        #expect(parts.count == 2)
    }

    @Test func aBusyBackgroundHasNoParts() {
        let stripes = (0 ..< 6).map { index in
            Rect(x: index * 10, y: 0, width: 10, height: Self.side, color: [UInt8(40 * index), 200, 90])
        }
        #expect(SubjectMask.parts(onPlainBackground: photo(stripes), keying: .studio).isEmpty)
    }

    /// A photo of many small things on a plain background (beads, buttons) mustn't build a full mask for each.
    @Test func onlyTheLargestPartsAreKept() {
        let beads = (0 ..< 12).map { index in
            Rect(x: 4 + (index % 4) * 14, y: 6 + (index / 4) * 16, width: 6 + index % 3, height: 6)
                .painted(Self.olive)
        }
        let parts = SubjectMask.parts(onPlainBackground: photo(beads), keying: .studio)
        #expect(parts.count == SubjectMask.mostParts)
        let sizes = parts.map { $0.count { $0 == 255 } }
        #expect(sizes == sizes.sorted(by: >))
        #expect(sizes.last ?? 0 >= 7 * 6, "the smallest beads are the ones left out")
    }
}
