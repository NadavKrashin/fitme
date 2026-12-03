import CoreGraphics
import CoreVideo
import Foundation

/// Apple's subject mask sometimes bites into an item, even on a clean shop photo: sleeves hanging beside the body are
/// the usual victims. On a plain background (a shop photo, a screenshot, a sheet) the item can also be found directly,
/// as everything that isn't background reachable from the border. The repaired mask keeps what Apple found plus those
/// plain-background regions that touch it, so a stray logo or watermark stays out. A busy background leaves Apple's
/// mask as it is.
enum SubjectMask {
    /// An opaque photo's pixels: RGBA, row by row from the top.
    struct Bitmap {
        let width: Int
        let height: Int
        let rgba: [UInt8]
    }

    /// How far a pixel may be from the background color (largest channel difference, 0...255) and still be background.
    private static let tolerance = 40
    /// Share of border pixels that must be background-colored for the background to count as plain.
    private static let plainBorderShare = 0.9
    /// On a neutral background, a gray no more colorful than this and at most `shadowDepth` darker is a shadow.
    private static let shadowChroma = 14
    private static let shadowDepth = 80

    /// Apple's mask (0...1 per pixel), with the parts of the item a plain background shows it missed set to 1.
    /// Background the item encloses stays as Apple judged it: the inside of a coiled belt, or the gap between a bag's
    /// handles, is not the item.
    static func repaired(_ mask: [Float], photo: Bitmap) -> [Float] {
        guard mask.count == photo.width * photo.height, let plain = plainBackground(of: photo) else { return mask }
        let seeds = mask.indices.filter { mask[$0] > 0.5 && plain.foreground[$0] }
        let item = flood(from: seeds, through: plain.foreground, width: photo.width)
        return mask.indices.map { item[$0] && !plain.enclosedBackground[$0] ? 1 : mask[$0] }
    }

    /// On a photo whose border is one plain color: the foreground (what the border can't reach through
    /// background-colored and shadow-colored pixels, with anything it encloses), and the background it encloses.
    /// A hole is told from a pale patch of the item by what's in it: the background's own color shows through a
    /// hole, along with any shadow beside it, while a light grey print is shadow-colored all over. Nil when the
    /// border isn't one plain color.
    private static func plainBackground(of photo: Bitmap) -> (foreground: [Bool], enclosedBackground: [Bool])? {
        let count = photo.width * photo.height
        guard photo.width > 2, photo.height > 2, photo.rgba.count == count * 4 else { return nil }
        let border = borderIndices(width: photo.width, height: photo.height)
        let background = medianColor(of: border, in: photo)
        let colors = (0 ..< count).map { color(at: $0, in: photo) }
        let passable = colors.map { isBackground($0, comparedWith: background) }
        let plain = border.count { passable[$0] }
        guard Double(plain) >= plainBorderShare * Double(border.count) else { return nil }
        let foreground = flood(from: border, through: passable, width: photo.width).map { !$0 }
        let enclosedPale = (0 ..< count).map { passable[$0] && foreground[$0] }
        let showingBackground = (0 ..< count).filter {
            enclosedPale[$0] && colors[$0].difference(from: background) <= tolerance
        }
        return (foreground, flood(from: showingBackground, through: enclosedPale, width: photo.width))
    }

    // MARK: Colors

    private struct Color {
        let r: Int, g: Int, b: Int

        var chroma: Int {
            max(r, g, b) - min(r, g, b)
        }

        var lightness: Int {
            (r + g + b) / 3
        }

        func difference(from other: Color) -> Int {
            max(abs(r - other.r), abs(g - other.g), abs(b - other.b))
        }
    }

    private static func color(at index: Int, in photo: Bitmap) -> Color {
        let offset = index * 4
        return Color(r: Int(photo.rgba[offset]), g: Int(photo.rgba[offset + 1]), b: Int(photo.rgba[offset + 2]))
    }

    private static func isBackground(_ pixel: Color, comparedWith background: Color) -> Bool {
        if pixel.difference(from: background) <= tolerance {
            return true
        }
        return background.chroma <= shadowChroma && pixel.chroma <= shadowChroma
            && pixel.lightness < background.lightness && pixel.lightness >= background.lightness - shadowDepth
    }

    private static func medianColor(of indices: [Int], in photo: Bitmap) -> Color {
        let colors = indices.map { color(at: $0, in: photo) }
        func median(_ channel: (Color) -> Int) -> Int {
            colors.map(channel).sorted()[colors.count / 2]
        }
        return Color(r: median(\.r), g: median(\.g), b: median(\.b))
    }

    // MARK: Regions

    private static func borderIndices(width: Int, height: Int) -> [Int] {
        let rows = (0 ..< width).flatMap { [$0, (height - 1) * width + $0] }
        let columns = (1 ..< height - 1).flatMap { [$0 * width, $0 * width + width - 1] }
        return rows + columns
    }

    /// Every pixel reachable from `seeds` through `open` pixels, moving up, down, left and right.
    private static func flood(from seeds: [Int], through open: [Bool], width: Int) -> [Bool] {
        var reached = [Bool](repeating: false, count: open.count)
        var pending: [Int] = []
        func visit(_ index: Int) {
            guard open[index], !reached[index] else { return }
            reached[index] = true
            pending.append(index)
        }
        seeds.forEach(visit)
        while let index = pending.popLast() {
            let x = index % width
            if x > 0 {
                visit(index - 1)
            }
            if x < width - 1 {
                visit(index + 1)
            }
            if index >= width {
                visit(index - width)
            }
            if index + width < open.count {
                visit(index + width)
            }
        }
        return reached
    }
}

// MARK: - Core Graphics

extension SubjectMask.Bitmap {
    /// The image drawn on white, so a transparent shop image reads as a plain white background.
    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer in
            guard let context = SubjectMask.context(width: width, height: height, data: buffer.baseAddress) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, rgba: rgba)
    }
}

extension SubjectMask {
    /// A Vision mask (one 32-bit float per pixel) as values row by row from the top, or nil if it isn't that format.
    static func values(of buffer: CVPixelBuffer) -> [Float]? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        return (0 ..< height).flatMap { y in
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
            return (0 ..< width).map { row[$0] }
        }
    }

    /// The photo with `alpha` as its transparency, cropped to the visible pixels; nil if nothing is visible.
    static func cutout(_ photo: Bitmap, alpha: [Float]) -> CGImage? {
        var rgba = photo.rgba
        var bounds = CGRect.null
        for index in alpha.indices {
            let value = min(max(alpha[index], 0), 1)
            for channel in 0 ..< 3 {
                rgba[index * 4 + channel] = UInt8((Float(rgba[index * 4 + channel]) * value).rounded())
            }
            rgba[index * 4 + 3] = UInt8((value * 255).rounded())
            guard value > 0.01 else { continue }
            let pixel = CGRect(x: index % photo.width, y: index / photo.width, width: 1, height: 1)
            bounds = bounds.union(pixel)
        }
        guard !bounds.isNull else { return nil }
        let image = rgba.withUnsafeMutableBytes { buffer in
            context(width: photo.width, height: photo.height, data: buffer.baseAddress)?.makeImage()
        }
        return image?.cropping(to: bounds)
    }

    fileprivate static func context(width: Int, height: Int, data: UnsafeMutableRawPointer?) -> CGContext? {
        CGContext(
            data: data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
