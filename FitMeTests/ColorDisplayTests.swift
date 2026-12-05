import FitEngine
import Foundation
import Testing
@testable import FitMe

/// Labels and the closet's color filter name a very dark color by its hue when it shows one: the engine calls it
/// neutral, and keeps doing so.
struct ColorDisplayTests {
    /// A color from OKLab lightness, chroma and hue in degrees.
    private func color(_ lightness: Double, _ chroma: Double, _ hue: Double) -> OKLCH {
        let radians = hue * .pi / 180
        return OKLab(L: lightness, a: chroma * cos(radians), b: chroma * sin(radians)).lch
    }

    @Test(arguments: [
        ("#26382B", ColorFamily.green, "dark green"),
        ("#191D28", .navy, "navy"),
        ("#141823", .navy, "navy"),
        ("#1F1A11", .black, "black"),
    ])
    func darkColorsAreNamedByTheirHue(hex: String, shown: ColorFamily, name: String) {
        let swatch = ItemColor(hex: hex)
        #expect(swatch.displayFamily == shown)
        #expect(swatch.name == name)
        #expect(swatch.lch.neutrality == .neutral, "the engine's neutral is unchanged")
    }

    /// Plain blacks and dark greys, warm and cool, stay as they are, as does a brown biker jacket's dark brown.
    @Test(arguments: ["#1A1A1A", "#131313", "#4A4A4C", "#1E1C1A", "#1B1D20", "#3D3A38", "#362C24", "#4E4237"])
    func plainDarkNeutralsKeepTheirFamily(hex: String) {
        let swatch = ItemColor(hex: hex)
        #expect(swatch.displayFamily == swatch.family)
        #expect([ColorFamily.black, .charcoal].contains(swatch.family))
    }

    @Test func itTakesEnoughColorForItsDarkness() {
        #expect(ColorFamily.shown(for: color(0.2, 0.0199, 260)) == .black, "under the floor")
        #expect(ColorFamily.shown(for: color(0.2, 0.020, 260)) == .navy)
        #expect(ColorFamily.shown(for: color(0.3, 0.0268, 260)) == .charcoal, "a ratio under 0.09")
        #expect(ColorFamily.shown(for: color(0.3, 0.0272, 260)) == .navy)
        #expect(ColorFamily.shown(for: color(0.45, 0.034, 260)) == .charcoal, "not dark enough")
        #expect(ColorFamily.shown(for: color(0.3, 0.036, 260)) == ColorFamily(color(0.3, 0.036, 260)), "not neutral")
    }

    @Test func theHueDecidesTheName() {
        func shown(_ hue: Double) -> ColorFamily {
            ColorFamily.shown(for: color(0.25, 0.03, hue))
        }
        #expect(shown(214.5) == .green)
        #expect(shown(215.5) == .navy)
        #expect(shown(274.5) == .navy)
        #expect(shown(275.5) == .purple)
        #expect(shown(5) == .red)
        #expect(shown(350) == .red)
        #expect(shown(40) == .brown)
        #expect(shown(100) == .olive)
        #expect(shown(150) == .green)
    }

    @Test func aNavySweaterIsFoundUnderNavy() {
        let sweater = Item(
            id: "s", name: "Navy sweater", category: .top, colors: [ItemColor(hex: "#191D28")], formality: 2, warmth: 3
        )
        #expect(ClosetFilter(colors: [.navy]).matches(sweater, brand: nil))
        #expect(!ClosetFilter(colors: [.black]).matches(sweater, brand: nil))
        #expect(ClosetFilter.Options([(sweater, nil)]).colors == [.navy])
        #expect(sweater.colors[0].family == .black, "scoring still reads it as the engine does")
    }
}
