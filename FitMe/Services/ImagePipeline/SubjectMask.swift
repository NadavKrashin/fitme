import CoreGraphics
import CoreVideo
import Foundation

/// Apple's subject mask sometimes bites into an item, even on a clean shop photo: sleeves hanging beside the body are
/// the usual victims. On a plain background (a shop photo, a screenshot, a sheet) the item can also be found directly,
/// as everything that isn't background reachable from the border. The repaired mask keeps what Apple found plus those
/// plain-background regions that touch it, so a stray logo or watermark stays out. A busy background leaves Apple's
/// mask as it is.
///
/// Where Vision isn't there (the Simulator) or finds nothing, a plain background alone is enough to find the item: the
/// standalone mode. It also cuts a studio photo out of the plain background it was drawn on.
enum SubjectMask {
    /// An opaque photo's pixels: RGBA, row by row from the top.
    struct Bitmap {
        let width: Int
        let height: Int
        let rgba: [UInt8]
    }

    /// How background is told from the item on a plain background.
    struct Keying {
        /// How far a pixel may be from the background color (largest channel difference, 0...255) and still be
        /// background.
        let tolerance: Int
        /// On a neutral background, a gray no more colorful than `shadowChroma` and at most this much darker is a
        /// shadow. 0: nothing darker than the background is.
        let shadowDepth: Int
        /// Whether the standalone mode closes thin cracks in what it keyed (`closed`) before splitting it into parts:
        /// a studio drawing's light piece has creases and zips as light as its background.
        var closesCracks = false

        /// A photo someone took: a sheet or a shop's backdrop, unevenly lit, with soft shadows around the item.
        static let photo = Keying(tolerance: 40, shadowDepth: 80)
        /// A studio photo drawn on white or gray: an even background, so a white or pale gray piece on gray (the
        /// background chosen for it) is still told apart. A shadow may be only faint, or a light gray piece
        /// on white would count as one.
        static let studio = Keying(tolerance: 24, shadowDepth: 30, closesCracks: true)
    }

    /// Share of border pixels that must be background-colored for the background to count as plain.
    private static let plainBorderShare = 0.9
    private static let shadowChroma = 14
    /// The most parts the standalone mode returns, largest first: as many as Vision's instances are capped at.
    static let mostParts = 8
    /// A part of the standalone mode's foreground smaller than this share of the photo is a speck, not a piece.
    private static let smallestPart = 0.005
    /// A hole in a studio piece is an opening when at least this share of it is within `flatBackground` of the
    /// drawing's background. Measured on what saved drawings enclose: openings (a tote's handles, a biker belt's
    /// buckle)
    /// 0.47 to 0.94; pale spots in acid-wash jeans and shading in a cream jacket 0.00 to 0.28.
    private static let openingShare = 0.4
    private static let flatBackground = 6

    /// Apple's mask (0...255 per pixel), with the parts of the item a plain background shows it missed set to 255.
    /// Background the item encloses stays as Apple judged it: the inside of a coiled belt, or the gap between a bag's
    /// handles, is not the item.
    /// `keying` tells background from the item: `.photo` for a photo someone took, `.studio` for a studio drawing.
    static func repaired(_ mask: [UInt8], photo: Bitmap, keying: Keying) -> [UInt8] {
        repaired([mask], photo: photo, keying: keying)[0]
    }

    /// Each of several masks of one photo repaired, reading its background once. Masks are a byte a pixel and are
    /// replaced one at a time, so eight of a 1600-pixel photo stay about 15 MB.
    static func repaired(_ masks: [[UInt8]], photo: Bitmap, keying: Keying) -> [[UInt8]] {
        let count = photo.width * photo.height
        guard masks.contains(where: { $0.count == count }), let plain = plainBackground(of: photo, keying: keying)
        else { return masks }
        var repaired = masks
        for index in repaired.indices where repaired[index].count == count {
            let mask = repaired[index]
            let seeds = mask.indices.filter { mask[$0] > 127 && plain.foreground[$0] }
            let item = flood(from: seeds, through: plain.foreground, width: photo.width)
            repaired[index] = mask.indices.map { item[$0] && !plain.enclosedBackground[$0] ? 255 : mask[$0] }
        }
        return repaired
    }

    /// The standalone mode: on a photo whose border is one plain color, each separate thing on it (a shirt; each shoe
    /// of a pair), as a mask of 0 and 255 per pixel, largest first. Background the item encloses is left out, as in
    /// `repaired`. Empty when the border isn't plain or nothing but specks is on it.
    static func parts(onPlainBackground photo: Bitmap, keying: Keying) -> [[UInt8]] {
        guard let plain = plainBackground(of: photo, keying: keying) else { return [] }
        var item = plain.foreground.indices.map { plain.foreground[$0] && !plain.enclosedBackground[$0] }
        // Closed before specks are dropped: a crease that cuts a cuff off would otherwise leave it a speck of its own.
        if keying.closesCracks {
            let radius = crackRadius(width: photo.width, height: photo.height)
            item = closed(item.map { $0 ? 255 : 0 }, width: photo.width, height: photo.height, radius: radius)
                .map { $0 > 127 }
            item = withSpotsFilled(item, in: photo, background: plain.borderColor)
        }
        let smallest = Int(smallestPart * Double(item.count))
        // Capped before a full mask is built for each: a photo of beads or buttons has hundreds of regions.
        return regions(of: item, width: photo.width)
            .filter { $0.count >= smallest }
            .sorted { $0.count > $1.count }
            .prefix(mostParts)
            .map { region in
                var mask = [UInt8](repeating: 0, count: item.count)
                for index in region {
                    mask[index] = 255
                }
                return mask
            }
    }

    /// On a photo whose border is one plain color: the foreground (what the border can't reach through
    /// background-colored and shadow-colored pixels, with anything it encloses), and the background it encloses.
    /// A hole is told from a pale patch of the item by what's in it: the background's own color shows through a
    /// hole, along with any shadow beside it, while a light grey print is shadow-colored all over. Nil when the
    /// border isn't one plain color.
    private static func plainBackground(
        of photo: Bitmap,
        keying: Keying
    ) -> PlainBackground? {
        let count = photo.width * photo.height
        guard photo.width > 2, photo.height > 2, photo.rgba.count == count * 4 else { return nil }
        let border = borderIndices(width: photo.width, height: photo.height)
        let background = medianColor(of: border, in: photo)
        // Colors are read as needed, not kept: a list of them for a 1600-pixel photo would take 46 MB.
        let passable = (0 ..< count).map { isBackground(
            color(at: $0, in: photo),
            comparedWith: background,
            keying: keying
        ) }
        let plain = border.count { passable[$0] }
        guard Double(plain) >= plainBorderShare * Double(border.count) else { return nil }
        let foreground = flood(from: border, through: passable, width: photo.width).map { !$0 }
        let enclosedPale = (0 ..< count).map { passable[$0] && foreground[$0] }
        let showingBackground = (0 ..< count).filter {
            enclosedPale[$0] && color(at: $0, in: photo).difference(from: background) <= keying.tolerance
        }
        return PlainBackground(
            foreground: foreground,
            enclosedBackground: flood(from: showingBackground, through: enclosedPale, width: photo.width),
            borderColor: background
        )
    }

    private struct PlainBackground {
        let foreground: [Bool]
        let enclosedBackground: [Bool]
        let borderColor: Color
    }

    /// A photo's border, read the way the keyer reads it: the median color of its outermost pixels, and the share of
    /// them within a tolerance of it (largest channel difference, 0...255).
    struct Border: Equatable {
        let red: Int
        let green: Int
        let blue: Int
        let agreement: Double

        /// The largest channel difference from a gray of `level`.
        func difference(fromGray level: Int) -> Int {
            max(abs(red - level), abs(green - level), abs(blue - level))
        }
    }

    static func border(of photo: Bitmap, tolerance: Int) -> Border? {
        guard photo.width > 2, photo.height > 2, photo.rgba.count == photo.width * photo.height * 4 else { return nil }
        let border = borderIndices(width: photo.width, height: photo.height)
        let median = medianColor(of: border, in: photo)
        let agreeing = border.count { color(at: $0, in: photo).difference(from: median) <= tolerance }
        return Border(
            red: median.r,
            green: median.g,
            blue: median.b,
            agreement: Double(agreeing) / Double(border.count)
        )
    }

    // MARK: Cracks

    /// The radius of a studio cutout's closing, as a share of the drawing's long side: 0.6%, 6 pixels on a 1024
    /// drawing.
    /// A light piece's creases, zips and collar edge can be as light as the background it's drawn on, so keying cuts
    /// them out as cracks a few pixels wide; a gap up to about twice this (13 pixels) with piece on both sides is
    /// filled. Real gaps are wider and stay: between an arm and the body, the neckline's opening, inside a handle.
    private static let crackShare = 0.006

    static func crackRadius(width: Int, height: Int) -> Int {
        max(1, Int((crackShare * Double(max(width, height))).rounded()))
    }

    /// A morphological closing: each pixel the largest value within `radius` (a square), then the smallest. Fills
    /// gaps and notches narrower than about twice the radius; a convex outline doesn't grow, and a hole or gap wider
    /// than that stays. Outside the photo counts for neither, so a piece touching its edge loses nothing.
    static func closed(_ mask: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        guard radius > 0, width > 0, height > 0, mask.count == width * height else { return mask }
        var result = mask
        for (horizontal, largest) in [(true, true), (false, true), (true, false), (false, false)] {
            result = extreme(
                of: result,
                size: (width, height),
                radius: radius,
                horizontal: horizontal,
                largest: largest
            )
        }
        return result
    }

    /// One separable pass: each pixel the largest (or smallest) value within `radius` along its row or column.
    private static func extreme(
        of input: [UInt8],
        size: (width: Int, height: Int),
        radius: Int,
        horizontal: Bool,
        largest: Bool
    ) -> [UInt8] {
        let (width, height) = size
        let (lines, length, step, lineStep) = horizontal ? (height, width, 1, width) : (width, height, width, 1)
        var output = [UInt8](repeating: 0, count: input.count)
        input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                for line in 0 ..< lines {
                    let start = line * lineStep
                    for position in 0 ..< length {
                        let low = max(0, position - radius), high = min(length - 1, position + radius)
                        var value = source[start + low * step]
                        for other in stride(from: low + 1, through: high, by: 1) {
                            let next = source[start + other * step]
                            value = largest ? max(value, next) : min(value, next)
                        }
                        target[start + position * step] = value
                    }
                }
            }
        }
        return output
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

    private static func isBackground(_ pixel: Color, comparedWith background: Color, keying: Keying) -> Bool {
        if pixel.difference(from: background) <= keying.tolerance {
            return true
        }
        return background.chroma <= shadowChroma && pixel.chroma <= shadowChroma
            && pixel.lightness < background.lightness
            && pixel.lightness >= background.lightness - keying.shadowDepth
    }

    private static func medianColor(of indices: [Int], in photo: Bitmap) -> Color {
        let colors = indices.map { color(at: $0, in: photo) }
        func median(_ channel: (Color) -> Int) -> Int {
            colors.map(channel).sorted()[colors.count / 2]
        }
        return Color(r: median(\.r), g: median(\.g), b: median(\.b))
    }

    /// `item` with each hole in it that isn't an opening filled. Pale spots in a drawn piece (acid-wash jeans on gray)
    /// key as background, linked to the border by paths of pale texture; the closing cuts those paths and leaves the
    /// spots as square holes. A real opening (a buckle's, a bag handle's) shows the drawing's flat background itself;
    /// a spot is the piece's own texture, only near it in color.
    private static func withSpotsFilled(_ item: [Bool], in photo: Bitmap, background: Color) -> [Bool] {
        let empty = item.map { !$0 }
        let outside = flood(
            from: borderIndices(width: photo.width, height: photo.height),
            through: empty,
            width: photo.width
        )
        var filled = item
        let holes = empty.indices.map { empty[$0] && !outside[$0] }
        let spots = regions(of: holes, width: photo.width)
            .filter { !showsBackground($0, of: photo, background: background) }
        for index in spots.joined() {
            filled[index] = true
        }
        return filled
    }

    /// Whether enclosed background shows the drawing's background itself (an opening), rather than the piece's own
    /// pale texture.
    private static func showsBackground(_ region: [Int], of photo: Bitmap, background: Color) -> Bool {
        let flat = region.count { color(at: $0, in: photo).difference(from: background) <= flatBackground }
        return Double(flat) >= openingShare * Double(region.count)
    }

    // MARK: Regions

    private static func borderIndices(width: Int, height: Int) -> [Int] {
        let rows = (0 ..< width).flatMap { [$0, (height - 1) * width + $0] }
        let columns = (1 ..< height - 1).flatMap { [$0 * width, $0 * width + width - 1] }
        return rows + columns
    }

    /// The separate regions of `open` pixels, each as its pixels' indices.
    private static func regions(of open: [Bool], width: Int) -> [[Int]] {
        var taken = [Bool](repeating: false, count: open.count)
        var regions: [[Int]] = []
        var pending: [Int] = []
        for start in open.indices where open[start] && !taken[start] {
            var region: [Int] = []
            taken[start] = true
            pending.append(start)
            while let index = pending.popLast() {
                region.append(index)
                forEachNeighbor(of: index, width: width, count: open.count) { neighbor in
                    guard open[neighbor], !taken[neighbor] else { return }
                    taken[neighbor] = true
                    pending.append(neighbor)
                }
            }
            regions.append(region)
        }
        return regions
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
            forEachNeighbor(of: index, width: width, count: open.count, visit)
        }
        return reached
    }

    private static func forEachNeighbor(of index: Int, width: Int, count: Int, _ body: (Int) -> Void) {
        let x = index % width
        if x > 0 {
            body(index - 1)
        }
        if x < width - 1 {
            body(index + 1)
        }
        if index >= width {
            body(index - width)
        }
        if index + width < count {
            body(index + width)
        }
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

    /// The pixels as an opaque image.
    var image: CGImage? {
        var copy = rgba
        return copy.withUnsafeMutableBytes { buffer in
            SubjectMask.context(width: width, height: height, data: buffer.baseAddress)?.makeImage()
        }
    }
}

extension SubjectMask {
    /// A Vision mask (one 32-bit float per pixel) as a byte per pixel (0...255), row by row from the top, or nil if it
    /// isn't that format. A byte, not a float: eight masks of a 1600-pixel photo as floats would take 61 MB.
    static func alpha(of buffer: CVPixelBuffer) -> [UInt8]? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var alpha = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
            for x in 0 ..< width {
                alpha[y * width + x] = UInt8((min(max(row[x], 0), 1) * 255).rounded())
            }
        }
        return alpha
    }

    /// Below this, a pixel is a faint fringe that shouldn't widen the frame around the item.
    static let visibleAlpha: Float = 0.1

    /// The photo with `alpha` as its transparency, cropped to the visible pixels, and where those were in the photo
    /// (pixels, from the top left). Nil if nothing is visible.
    static func cutout(_ photo: Bitmap, alpha: [Float]) -> (image: CGImage, bounds: CGRect)? {
        guard alpha.count == photo.width * photo.height else { return nil }
        var rgba = photo.rgba
        var (minX, minY, maxX, maxY) = (Int.max, Int.max, -1, -1)
        for index in alpha.indices {
            let value = min(max(alpha[index], 0), 1)
            for channel in 0 ..< 3 {
                rgba[index * 4 + channel] = UInt8((Float(rgba[index * 4 + channel]) * value).rounded())
            }
            rgba[index * 4 + 3] = UInt8((value * 255).rounded())
            guard value > visibleAlpha else { continue }
            let x = index % photo.width, y = index / photo.width
            (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
        }
        guard maxX >= 0 else { return nil }
        let bounds = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        let image = rgba.withUnsafeMutableBytes { buffer in
            context(width: photo.width, height: photo.height, data: buffer.baseAddress)?.makeImage()
        }
        return image?.cropping(to: bounds).map { ($0, bounds) }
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
