import FitEngine
import Foundation
import Testing
@testable import FitMe

/// White balance and exposure from a photo's neutral background, on small synthetic photos.
struct PhotoCorrectionTests {
    private static let side = 40

    /// A photo of `background` with a patch of `patch` in the middle quarter, and which pixels are background.
    private func photo(background: [UInt8], patch: [UInt8]) -> (SubjectMask.Bitmap, [Bool]) {
        let inPatch = (0 ..< Self.side * Self.side).map { index in
            let x = index % Self.side, y = index / Self.side
            return (10 ..< 30).contains(x) && (10 ..< 30).contains(y)
        }
        let rgba: [UInt8] = inPatch.flatMap { isPatch -> [UInt8] in (isPatch ? patch : background) + [255] }
        return (SubjectMask.Bitmap(width: Self.side, height: Self.side, rgba: rgba), inPatch.map(!))
    }

    private func color(at x: Int, _ y: Int, in bitmap: SubjectMask.Bitmap) -> ItemColor {
        let offset = (y * bitmap.width + x) * 4
        let rgb = RGB(
            r: Double(bitmap.rgba[offset]) / 255,
            g: Double(bitmap.rgba[offset + 1]) / 255,
            b: Double(bitmap.rgba[offset + 2]) / 255
        )
        return ItemColor(hex: rgb.hex)
    }

    /// A white sheet under a warm lamp, as in an owner's photo, with a red sweater on it.
    @Test func aWarmSheetTurnsWhiteAndTheRedStaysRed() {
        let (bitmap, background) = photo(background: [231, 216, 195], patch: [176, 48, 30])

        let corrected = PhotoCorrection.read(bitmap, background: background).correction.applied(to: bitmap)

        let sheet = color(at: 2, 2, in: corrected)
        #expect(sheet.lch.C < 0.015, "the sheet should be neutral, got \(sheet.hex)")
        #expect(sheet.lab.L > 0.88, "and bright, got \(sheet.hex)")
        let sweater = color(at: 20, 20, in: corrected)
        #expect(sweater.lch.neutrality == .chromatic)
        #expect(OKLCH.hueDistance(sweater.lch.h, 29) < 20, "expected red, got \(sweater.hex)")
    }

    /// A dim room: the sheet is gray, and comes out white.
    @Test func aDimPhotoIsBrightened() {
        let (bitmap, background) = photo(background: [190, 190, 186], patch: [30, 40, 70])

        let corrected = PhotoCorrection.read(bitmap, background: background).correction.applied(to: bitmap)

        #expect(color(at: 2, 2, in: corrected).lab.L > color(at: 2, 2, in: bitmap).lab.L + 0.04)
    }

    /// The whitest part of the background is the reference, not the brightest: a bright oak floor beside a dimmer
    /// white sheet doesn't turn the photo blue.
    @Test func aBrightWoodenFloorIsNotTakenForWhite() {
        let side = Self.side
        let rgba: [UInt8] = (0 ..< side * side).flatMap { index -> [UInt8] in
            let x = index % side, y = index / side
            if (10 ..< 30).contains(x), (10 ..< 30).contains(y) {
                return [85, 75, 67, 255] // the jacket
            }
            return (y < 10 ? [224, 184, 117] : [196, 196, 198]) + [255] // the floor, then the sheet
        }
        let bitmap = SubjectMask.Bitmap(width: side, height: side, rgba: rgba)
        let background = (0 ..< side * side).map { index in
            !((10 ..< 30).contains(index % side) && (10 ..< 30).contains(index / side))
        }

        let correction = PhotoCorrection.read(bitmap, background: background).correction

        #expect(abs(correction.red - correction.blue) < 0.05, "\(correction)")
    }

    /// A green lawn says nothing about the light: the sweater barely moves.
    @Test func withNothingNeutralAroundTheColorBarelyMoves() {
        let (bitmap, background) = photo(background: [60, 150, 50], patch: [176, 48, 30])

        let correction = PhotoCorrection.read(bitmap, background: background).correction
        let corrected = correction.applied(to: bitmap)

        for gain in [correction.red, correction.green, correction.blue] {
            #expect((0.94 ... 1.06).contains(gain))
        }
        let before = color(at: 20, 20, in: bitmap), after = color(at: 20, 20, in: corrected)
        #expect(before.lab.distance(to: after.lab) < 0.03)
    }

    /// Nadav's grey jeans in strong sun: the whitest background was sunlit pavement, slightly warm, and the photo was
    /// already bright. Reading the pavement as white pushed the jeans near-white and blue (gains R1.26 G1.54 B2.14).
    /// A reference that isn't clearly white only narrows the white balance, and a bright photo isn't brightened.
    @Test func aSunlitWarmReferenceNeitherBrightensNorTurnsGreyJeansBlue() throws {
        let side = Self.side
        let rgba: [UInt8] = (0 ..< side * side).flatMap { index -> [UInt8] in
            let x = index % side, y = index / side
            if (10 ..< 30).contains(x), (10 ..< 30).contains(y) {
                return [182, 178, 172, 255] // the jeans
            }
            return (y == 0 && x < 30 ? [250, 246, 240] : [216, 201, 174]) + [255] // sun glare, then the pavement
        }
        let bitmap = SubjectMask.Bitmap(width: side, height: side, rgba: rgba)
        let background = (0 ..< side * side).map { index in
            !((10 ..< 30).contains(index % side) && (10 ..< 30).contains(index / side))
        }

        let (correction, reading) = PhotoCorrection.read(bitmap, background: background)
        let corrected = correction.applied(to: bitmap)

        #expect(reading.isNeutral && !reading.isTrusted, "\(reading)")
        #expect(reading.exposure == 1, "already bright: \(reading)")
        let gains = [correction.red, correction.green, correction.blue]
        #expect(try #require(gains.max()) / #require(gains.min()) <= 1.2 + 1e-9, "\(correction)")
        let before = color(at: 20, 20, in: bitmap), after = color(at: 20, 20, in: corrected)
        #expect(after.lch.C < 0.02, "the jeans stay grey, got \(after.hex)")
        #expect(after.lab.L < before.lab.L + 0.03, "and no lighter, got \(after.hex) from \(before.hex)")
    }

    /// A dim gray sheet asks for the most exposure, but a white logo on the piece would blow out: the lift stops short
    /// of the highlights.
    @Test func exposureStopsShortOfTheHighlights() {
        let side = Self.side
        let rgba: [UInt8] = (0 ..< side * side).flatMap { index -> [UInt8] in
            let x = index % side, y = index / side
            guard (10 ..< 30).contains(x), (10 ..< 30).contains(y) else { return [190, 190, 186, 255] }
            return (x < 20 ? [235, 235, 235] : [30, 40, 70]) + [255] // a white half and a navy half
        }
        let bitmap = SubjectMask.Bitmap(width: side, height: side, rgba: rgba)
        let background = (0 ..< side * side).map { index in
            !((10 ..< 30).contains(index % side) && (10 ..< 30).contains(index / side))
        }

        let (correction, reading) = PhotoCorrection.read(bitmap, background: background)
        let corrected = correction.applied(to: bitmap)

        #expect(reading.exposureWanted > reading.exposure, "\(reading)")
        #expect(reading.exposure > 1, "still brightened: \(reading)")
        let offset = (20 * side + 12) * 4
        #expect(corrected.rgba[offset ..< offset + 3].allSatisfy { $0 < 252 }, "the white isn't blown out")
        #expect(reading.clipping.allSatisfy { $0 == 0 }, "\(reading)")
    }

    @Test func aNeutralPhotoIsLeftAlone() {
        let (bitmap, background) = photo(background: [240, 240, 240], patch: [30, 40, 70])
        let correction = PhotoCorrection.read(bitmap, background: background).correction
        #expect(abs(correction.red - correction.blue) < 0.01)
        #expect(abs(correction.red - correction.green) < 0.01)
    }
}
