import FitEngine
import Foundation
import Testing
@testable import FitMe

/// The drawing's colors against the phone version's: the "added colors" measurement, which is only logged now (the
/// proxy's judge decides), and the background a piece is drawn on.
struct StudioFidelityTests {
    private let navy = ItemColor(hex: "#1F2A44", proportion: 0.55)
    private let white = ItemColor(hex: "#F2F0EA", proportion: 0.42)
    private let redLogo = ItemColor(hex: "#C0302A", proportion: 0.03)

    @Test func theSamePieceInCleanerLightAddsNoColor() {
        let studio = [
            ItemColor(hex: "#232E4A", proportion: 0.56),
            ItemColor(hex: "#F7F6F2", proportion: 0.41),
            ItemColor(hex: "#C4322B", proportion: 0.03),
        ]
        #expect(!StudioFidelity.addsColor(phone: [navy, white, redLogo], studio: studio))
    }

    @Test func aNewColorIsAnAddedColor() {
        let studio = [navy, white, ItemColor(hex: "#3E6B4A", proportion: 0.1)]
        #expect(StudioFidelity.addsColor(phone: [navy, white], studio: studio))
    }

    @Test func aHueShiftIsAnAddedColor() {
        let studio = [ItemColor(hex: "#1F3A2C", proportion: 0.55), ItemColor(hex: "#F2F0EA", proportion: 0.45)]
        #expect(StudioFidelity.addsColor(phone: [navy, white], studio: studio))
    }

    /// The baseline's refusals of faithful drawings: one color split into shading clusters on the phone, one flat color
    /// in the drawing (the biker jacket), and a lost color that was only the bed in the phone version (the navy sweater
    /// on a gray sheet). Neither adds a color, and neither is refused by palette any more.
    @Test func shadingAndAContaminatedPhoneVersionAddNoColor() {
        let biker = [
            ItemColor(hex: "#3F332B", proportion: 0.41), ItemColor(hex: "#504338", proportion: 0.35),
            ItemColor(hex: "#251D19", proportion: 0.15), ItemColor(hex: "#64584A", proportion: 0.09),
        ]
        let drawnBiker = [
            ItemColor(hex: "#3D372B", proportion: 0.8), ItemColor(hex: "#252117", proportion: 0.1),
            ItemColor(hex: "#615C50", proportion: 0.1),
        ]
        #expect(!StudioFidelity.addsColor(phone: biker, studio: drawnBiker))
        let sweaterOnSheet = [
            ItemColor(hex: "#141822", proportion: 0.4), ItemColor(hex: "#292E3E", proportion: 0.31),
            ItemColor(hex: "#AAABAC", proportion: 0.29),
        ]
        let drawnSweater = [ItemColor(hex: "#1C202D", proportion: 0.95), ItemColor(hex: "#2C2F3E", proportion: 0.05)]
        #expect(!StudioFidelity.addsColor(phone: sweaterOnSheet, studio: drawnSweater))
    }

    // MARK: Background

    @Test func aWhiteOrVeryLightPieceIsDrawnOnLightGray() {
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#F5F5F2")]) == .lightGray)
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#E2E2E0")]) == .lightGray)
        #expect(StudioBackground.choose(for: [navy, white]) == .lightGray, "white stripes would vanish into white")
    }

    /// The cream shearling, as measured from its crop in the first real redraw: drawn on white, its highlights were
    /// cut away with the background.
    @Test func aCreamPieceMeasuredFromItsCropIsDrawnOnGray() {
        let cream = [
            ItemColor(hex: "#C6C2BB", proportion: 0.48),
            ItemColor(hex: "#9F9C9C", proportion: 0.43),
            ItemColor(hex: "#787371", proportion: 0.09),
        ]
        #expect(StudioBackground.choose(for: cream) == .lightGray)
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#8A8580")]) == .white, "a mid tone stays on white")
    }

    /// Codex review: the gray must stand well clear of the lightest piece drawn on it, or cutting the piece back out
    /// erases it (#D4D4D4 on #BDBDBD was inside the keying tolerance).
    @Test func theGrayStandsClearOfEveryPieceDrawnOnIt() throws {
        let lightest = try #require((0 ... 255).first { level in
            let hex = String(format: "#%02X%02X%02X", level, level, level)
            return StudioBackground.choose(for: [ItemColor(hex: hex)]) == .lightGray
        })
        let gray = try #require(StudioBackground.lightGray.color.components?.first) * 255
        #expect(Int(gray.rounded()) == StudioBackground.lightGray.level)
        let tolerance = Double(SubjectMask.Keying.studio.tolerance)
        #expect(Double(lightest) - gray > tolerance + 10, "\(lightest) vs \(gray)")
        // Clear even of the lightest gray the drawing check accepts.
        let lightestAccepted = gray + Double(StudioBackground.drawnTolerance)
        #expect(Double(lightest) - lightestAccepted > tolerance + 5, "\(lightest) vs \(lightestAccepted)")
    }

    @Test func midAndDarkPiecesAreDrawnOnWhite() {
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#1F2A44")]) == .white)
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#C19A6B")]) == .white)
        #expect(StudioBackground.choose(for: [ItemColor(hex: "#1F2A44", proportion: 0.95), redLogo]) == .white)
        #expect(StudioBackground.choose(for: []) == .white)
    }
}
