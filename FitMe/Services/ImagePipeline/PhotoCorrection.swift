import FitEngine
import Foundation

/// White balance and exposure for a photo of clothes taken anywhere: a warm bedroom lamp turns a white sheet yellow
/// and a navy sweater brown, and a dim room makes everything muddy. The correction is one multiplier per color channel
/// in linear light, so it shifts the whole photo the way a different light would, never one color on its own.
///
/// The light is read from what should be neutral: the whitest part of the background (the bed, the sheet, the
/// wall), not merely the brightest, which in a bedroom is often the wooden floor. When nothing there looks neutral,
/// only a mild, bounded nudge is made, so a garment's real color can't move far.
struct PhotoCorrection: Equatable, Sendable {
    /// Multipliers on linear red, green and blue.
    let red: Double
    let green: Double
    let blue: Double

    static let none = PhotoCorrection(red: 1, green: 1, blue: 1)

    // MARK: Tuning

    /// Share of the background, whitest first, that stands for the light.
    private static let referenceShare = 0.2
    /// How much color counts against lightness in "whitest": a bright oak floor (OKLab lightness 0.8, chroma 0.1)
    /// ranks below a dimmer white sheet (0.77, 0.01).
    private static let chromaPenalty = 2.0
    /// Fewer background samples than this and there's nothing to read the light from.
    private static let minimumSamples = 50
    /// A reference this colorful (OKLab chroma) is still a white sheet in a room's light: sheets in owners' photos
    /// measure 0.006 to 0.033. Floors and bags measure 0.05 and up, and say nothing about the light.
    private static let neutralChroma = 0.045
    /// Darker than this (OKLab lightness), the whitest part of the background isn't a white surface.
    private static let neutralLightness = 0.6
    /// A reference this dark (OKLab lightness) isn't a white surface, so it says nothing about exposure.
    private static let whiteLightness = 0.72
    /// Where a white reference is brought, in linear light: about sRGB 233, bright without blowing out a white piece.
    private static let whiteTarget = 0.82
    /// White balance never moves a channel more than this, whatever the reference says: enough for a tungsten lamp
    /// (blue needs about 1.6), not for a sheet that's really colored.
    private static let balanceRange = 0.6 ... 1.7
    private static let exposureRange = 0.9 ... 1.5
    /// Without a neutral reference: how much of the gray-world correction is applied, and its limit per channel.
    private static let mildStrength = 0.25
    private static let mildRange = 0.94 ... 1.06
    /// Without a neutral reference, a photo darker than this (median linear luminance) is brightened toward it, at
    /// most by `mildExposureLimit`.
    private static let darkMedian = 0.12
    private static let mildExposureLimit = 1.3
    /// Every this-many pixels is sampled: plenty to read the light, and fast.
    private static let sampleStride = 5

    /// - Parameter background: Per pixel, whether it may be background (not the item).
    static func estimate(for photo: SubjectMask.Bitmap, background: [Bool]) -> PhotoCorrection {
        let samples = stride(from: 0, to: min(background.count, photo.width * photo.height), by: sampleStride)
            .filter { background[$0] }
            .map { (color: linear(at: $0, in: photo), whiteness: whiteness(at: $0, in: photo)) }
        guard samples.count >= minimumSamples else { return mild(for: photo) }
        let whitest = samples.sorted { $0.whiteness > $1.whiteness }
            .prefix(max(1, Int(Double(samples.count) * referenceShare)))
            .map(\.color)
        let reference = LinearColor.median(of: whitest)
        let lab = OKLab(reference.gammaEncoded)
        guard hypot(lab.a, lab.b) <= neutralChroma, lab.L >= neutralLightness, reference.luminance > 0 else {
            return mild(for: photo)
        }

        let exposure = lab.L >= whiteLightness ? clamp(whiteTarget / reference.luminance, to: exposureRange) : 1
        let y = reference.luminance
        return PhotoCorrection(
            red: clamp(y / reference.red, to: balanceRange) * exposure,
            green: clamp(y / reference.green, to: balanceRange) * exposure,
            blue: clamp(y / reference.blue, to: balanceRange) * exposure
        )
    }

    /// Gray world, applied a quarter and kept within a few percent, and a lift for a dark photo.
    private static func mild(for photo: SubjectMask.Bitmap) -> PhotoCorrection {
        let samples = stride(from: 0, to: photo.width * photo.height, by: sampleStride)
            .map { linear(at: $0, in: photo) }
        guard !samples.isEmpty else { return .none }
        let count = Double(samples.count)
        let mean = LinearColor(
            red: samples.map(\.red).reduce(0, +) / count,
            green: samples.map(\.green).reduce(0, +) / count,
            blue: samples.map(\.blue).reduce(0, +) / count
        )
        let median = samples.map(\.luminance).sorted()[samples.count / 2]
        let exposure = median > 0 && median < darkMedian ? min(mildExposureLimit, darkMedian / median) : 1
        func gain(_ channel: Double) -> Double {
            guard channel > 0 else { return 1 }
            return clamp(pow(mean.luminance / channel, mildStrength), to: mildRange) * exposure
        }
        return PhotoCorrection(red: gain(mean.red), green: gain(mean.green), blue: gain(mean.blue))
    }

    /// The photo with the correction applied to every pixel.
    func applied(to photo: SubjectMask.Bitmap) -> SubjectMask.Bitmap {
        guard self != .none else { return photo }
        let tables = [red, green, blue].map { gain in
            (0 ... 255).map { value in
                let corrected = min(1, Self.linearTable[value] * gain)
                return UInt8((Self.gammaEncode(corrected) * 255).rounded())
            }
        }
        var rgba = photo.rgba
        for index in stride(from: 0, to: rgba.count, by: 4) {
            rgba[index] = tables[0][Int(rgba[index])]
            rgba[index + 1] = tables[1][Int(rgba[index + 1])]
            rgba[index + 2] = tables[2][Int(rgba[index + 2])]
        }
        return SubjectMask.Bitmap(width: photo.width, height: photo.height, rgba: rgba)
    }

    // MARK: Color math

    private struct LinearColor {
        let red: Double, green: Double, blue: Double

        var luminance: Double {
            0.2126 * red + 0.7152 * green + 0.0722 * blue
        }

        var gammaEncoded: RGB {
            let encode = PhotoCorrection.gammaEncode
            return RGB(r: encode(red), g: encode(green), b: encode(blue))
        }

        static func median(of colors: [LinearColor]) -> LinearColor {
            func median(_ channel: (LinearColor) -> Double) -> Double {
                colors.map(channel).sorted()[colors.count / 2]
            }
            return LinearColor(red: median(\.red), green: median(\.green), blue: median(\.blue))
        }
    }

    private static let linearTable: [Double] = (0 ... 255).map { value in
        let c = Double(value) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func gammaEncode(_ c: Double) -> Double {
        let clamped = min(max(c, 0), 1)
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055
    }

    /// Lightness less color, in OKLab: what a white surface has most of.
    private static func whiteness(at index: Int, in photo: SubjectMask.Bitmap) -> Double {
        let offset = index * 4
        let lab = OKLab(RGB(
            r: Double(photo.rgba[offset]) / 255,
            g: Double(photo.rgba[offset + 1]) / 255,
            b: Double(photo.rgba[offset + 2]) / 255
        ))
        return lab.L - chromaPenalty * hypot(lab.a, lab.b)
    }

    private static func linear(at index: Int, in photo: SubjectMask.Bitmap) -> LinearColor {
        let offset = index * 4
        return LinearColor(
            red: linearTable[Int(photo.rgba[offset])],
            green: linearTable[Int(photo.rgba[offset + 1])],
            blue: linearTable[Int(photo.rgba[offset + 2])]
        )
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
