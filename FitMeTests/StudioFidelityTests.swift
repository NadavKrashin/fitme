import FitEngine
import Foundation
import Testing
@testable import FitMe

/// A studio photo is kept only when it shows the same piece: every color, down to a logo, and the main colors' shares.
struct StudioFidelityTests {
    private let navy = ItemColor(hex: "#1F2A44", proportion: 0.55)
    private let white = ItemColor(hex: "#F2F0EA", proportion: 0.42)
    private let redLogo = ItemColor(hex: "#C0302A", proportion: 0.03)

    @Test func theSamePieceInCleanerLightPasses() {
        let studio = [
            ItemColor(hex: "#232E4A", proportion: 0.56),
            ItemColor(hex: "#F7F6F2", proportion: 0.41),
            ItemColor(hex: "#C4322B", proportion: 0.03),
        ]
        #expect(StudioFidelity.problem(phone: [navy, white, redLogo], studio: studio) == nil)
    }

    /// Two shades close enough to be one color in either light: each must not claim the other's share (Codex review).
    @Test func nearShadesAreNotCountedTwice() {
        let shades = [ItemColor(hex: "#404040", proportion: 0.5), ItemColor(hex: "#606060", proportion: 0.5)]
        #expect(StudioFidelity.problem(phone: shades, studio: shades) == nil)
    }

    /// Codex review: a dark gray redrawn as mostly light gray mustn't pass by way of a mid gray between them.
    @Test func aDarkPieceRedrawnLightFailsEvenWithAShadeBetween() {
        let dark = [ItemColor(hex: "#3A3A3A", proportion: 1)]
        let light = [ItemColor(hex: "#8F8F8F", proportion: 0.9), ItemColor(hex: "#636363", proportion: 0.1)]
        #expect(StudioFidelity.problem(phone: dark, studio: light) != nil)
    }

    /// One navy in the phone's light can be two close navies in the studio's: their shares add up.
    @Test func aColorSplitIntoTwoCloseShadesPasses() {
        let navy = [ItemColor(hex: "#1F2A44", proportion: 1)]
        let shades = [ItemColor(hex: "#1F2A44", proportion: 0.6), ItemColor(hex: "#28344F", proportion: 0.4)]
        #expect(StudioFidelity.problem(phone: navy, studio: shades) == nil)
    }

    @Test func aHueShiftFails() {
        let studio = [ItemColor(hex: "#1F3A2C", proportion: 0.55), ItemColor(hex: "#F2F0EA", proportion: 0.45)]
        #expect(StudioFidelity.problem(phone: [navy, white], studio: studio) != nil)
    }

    @Test func aLostLogoFails() {
        let studio = [ItemColor(hex: "#1F2A44", proportion: 0.57), ItemColor(hex: "#F2F0EA", proportion: 0.43)]
        #expect(StudioFidelity
            .problem(phone: [navy, white, redLogo], studio: studio) == "a color of the piece is missing")
    }

    @Test func anAddedColorFails() {
        let studio = [navy, white, ItemColor(hex: "#3E6B4A", proportion: 0.1)]
        #expect(StudioFidelity.problem(phone: [navy, white], studio: studio) == "a color was added")
    }

    /// Navy and white stripes drawn as mostly white: the stripes changed width.
    @Test func stripesThatChangeWidthFail() {
        let studio = [ItemColor(hex: "#1F2A44", proportion: 0.2), ItemColor(hex: "#F2F0EA", proportion: 0.8)]
        #expect(StudioFidelity.problem(phone: [navy, white], studio: studio) == "a main color's share changed")
    }

    @Test func nothingDrawnFails() {
        #expect(StudioFidelity.problem(phone: [navy], studio: []) != nil)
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
