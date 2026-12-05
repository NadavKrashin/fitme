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
    /// The white balance's full range is for a reference that is clearly a white surface: this neutral (OKLab chroma)
    /// and this light. A sunlit pavement or a pale wall can pass for neutral without being white, and its slight
    /// tint, read as the light's, pushed grey jeans blue (gains R1.26 G1.54 B2.14). From the test set: sheets and
    /// walls under lamps measured chroma 0.001 to 0.019 at lightness 0.85 to 0.99 (a synthetic warm sheet, 0.033);
    /// the sunlit pavement 0.039 at 0.78, a tiled floor 0.044 and a wardrobe wall 0.043.
    private static let trustedChroma = 0.035
    private static let trustedLightness = 0.8
    /// For any other neutral reference, the gains may spread at most this much (largest over smallest).
    private static let untrustedSpread = 1.2
    private static let exposureRange = 0.9 ... 1.5
    /// Exposure never lifts the photo's highlights past this, in linear light: what's measured is the 99th
    /// percentile of each channel after white balance. A photo already that bright isn't brightened at all.
    private static let highlightCeiling = 0.95
    private static let highlightPercentile = 0.99
    /// Without a neutral reference: how much of the gray-world correction is applied, and its limit per channel.
    private static let mildStrength = 0.25
    private static let mildRange = 0.94 ... 1.06
    /// Without a neutral reference, a photo darker than this (median linear luminance) is brightened toward it, at
    /// most by `mildExposureLimit`.
    private static let darkMedian = 0.12
    private static let mildExposureLimit = 1.3
    /// Every this-many pixels is sampled: plenty to read the light, and fast.
    private static let sampleStride = 5

    /// How the light was read, for the ingestion runner's report: never used to correct anything.
    struct Reading: Equatable, Sendable {
        /// The whitest part of the background (OKLab), when there was enough background to read it.
        var referenceLightness: Double?
        var referenceChroma: Double?
        /// Whether that reference set the white balance (otherwise the mild nudge did).
        var isNeutral = false
        /// Whether the reference was trusted with the white balance's full range.
        var isTrusted = false
        /// What the reference asked for, and what the highlights allowed.
        var exposureWanted = 1.0
        var exposure = 1.0
        /// Share of the sampled pixels each channel (red, green, blue) clips after the correction.
        var clipping: [Double] = []
    }

    /// The correction, and how it was read.
    /// - Parameter background: Per pixel, whether it may be background (not the item).
    static func read(
        _ photo: SubjectMask.Bitmap,
        background: [Bool]
    ) -> (correction: PhotoCorrection, reading: Reading) {
        let all = stride(from: 0, to: photo.width * photo.height, by: sampleStride).map { linear(at: $0, in: photo) }
        var reading = Reading()
        let samples = stride(from: 0, to: min(background.count, photo.width * photo.height), by: sampleStride)
            .filter { background[$0] }
            .map { (color: linear(at: $0, in: photo), whiteness: whiteness(at: $0, in: photo)) }
        guard samples.count >= minimumSamples else { return finished(mild(all, reading: &reading), all, reading) }
        let whitest = samples.sorted { $0.whiteness > $1.whiteness }
            .prefix(max(1, Int(Double(samples.count) * referenceShare)))
            .map(\.color)
        let reference = LinearColor.median(of: whitest)
        let lab = OKLab(reference.gammaEncoded)
        let chroma = hypot(lab.a, lab.b)
        (reading.referenceLightness, reading.referenceChroma) = (lab.L, chroma)
        guard chroma <= neutralChroma, lab.L >= neutralLightness, reference.luminance > 0 else {
            return finished(mild(all, reading: &reading), all, reading)
        }
        reading.isNeutral = true
        reading.isTrusted = chroma <= trustedChroma && lab.L >= trustedLightness
        let y = reference.luminance
        var balance = [y / reference.red, y / reference.green, y / reference.blue]
            .map { clamp($0, to: balanceRange) }
        if !reading.isTrusted {
            balance = narrowed(balance, to: untrustedSpread, keepingLuminanceOf: reference)
        }
        reading.exposureWanted = lab.L >= whiteLightness ? clamp(whiteTarget / y, to: exposureRange) : 1
        reading.exposure = limited(reading.exposureWanted, balance: balance, photo: all)
        let correction = PhotoCorrection(
            red: balance[0] * reading.exposure,
            green: balance[1] * reading.exposure,
            blue: balance[2] * reading.exposure
        )
        return finished(correction, all, reading)
    }

    /// Gray world, applied a quarter and kept within a few percent, and a lift for a dark photo, within its highlights.
    private static func mild(_ samples: [LinearColor], reading: inout Reading) -> PhotoCorrection {
        guard !samples.isEmpty else { return .none }
        let count = Double(samples.count)
        let mean = LinearColor(
            red: samples.map(\.red).reduce(0, +) / count,
            green: samples.map(\.green).reduce(0, +) / count,
            blue: samples.map(\.blue).reduce(0, +) / count
        )
        let median = samples.map(\.luminance).sorted()[samples.count / 2]
        func balance(_ channel: Double) -> Double {
            guard channel > 0 else { return 1 }
            return clamp(pow(mean.luminance / channel, mildStrength), to: mildRange)
        }
        let gains = [balance(mean.red), balance(mean.green), balance(mean.blue)]
        reading.exposureWanted = median > 0 && median < darkMedian ? min(mildExposureLimit, darkMedian / median) : 1
        reading.exposure = limited(reading.exposureWanted, balance: gains, photo: samples)
        return PhotoCorrection(
            red: gains[0] * reading.exposure,
            green: gains[1] * reading.exposure,
            blue: gains[2] * reading.exposure
        )
    }

    /// `wanted` exposure, kept from lifting the white-balanced photo's highlights past `highlightCeiling`. Never below
    /// 1 because of them: a bright photo is left as bright as it is, not darkened.
    private static func limited(_ wanted: Double, balance: [Double], photo samples: [LinearColor]) -> Double {
        guard wanted > 1, !samples.isEmpty else { return wanted }
        let index = min(samples.count - 1, Int(Double(samples.count) * highlightPercentile))
        let highlight = [\LinearColor.red, \.green, \.blue].enumerated().map { channel, path in
            samples.map { $0[keyPath: path] }.sorted()[index] * balance[channel]
        }.max() ?? 0
        guard highlight > 0 else { return wanted }
        return max(1, min(wanted, highlightCeiling / highlight))
    }

    /// The gains brought within `spread` of each other (largest over smallest), evenly in log terms, then scaled so the
    /// reference keeps its luminance: a tint the reference may not owe to the light is only partly corrected.
    private static func narrowed(
        _ gains: [Double],
        to spread: Double,
        keepingLuminanceOf reference: LinearColor
    ) -> [Double] {
        guard let high = gains.max(), let low = gains.min(), low > 0, high / low > spread else { return gains }
        let logs = gains.map(log)
        let center = logs.reduce(0, +) / Double(logs.count)
        let factor = log(spread) / log(high / low)
        let narrowed = logs.map { exp(center + ($0 - center) * factor) }
        let luminance = 0.2126 * reference.red * narrowed[0] + 0.7152 * reference.green * narrowed[1]
            + 0.0722 * reference.blue * narrowed[2]
        guard luminance > 0 else { return gains }
        return narrowed.map { $0 * reference.luminance / luminance }
    }

    /// The correction with the share of pixels each channel clips once it's applied.
    private static func finished(
        _ correction: PhotoCorrection,
        _ samples: [LinearColor],
        _ reading: Reading
    ) -> (correction: PhotoCorrection, reading: Reading) {
        var reading = reading
        let count = Double(max(1, samples.count))
        reading.clipping = [
            Double(samples.count { $0.red * correction.red >= 1 }) / count,
            Double(samples.count { $0.green * correction.green >= 1 }) / count,
            Double(samples.count { $0.blue * correction.blue >= 1 }) / count,
        ]
        return (correction, reading)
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
