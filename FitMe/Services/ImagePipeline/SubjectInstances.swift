import CoreGraphics
import Foundation

/// The separate things lifted from one photo, one mask each. A photo of a jacket on a bed often holds more: the feet of
/// whoever took it, a bra and a shirt beside it. Only one of them is the piece being added.
struct SubjectInstances: Sendable {
    let width: Int
    let height: Int
    /// One mask per thing (0...255 per pixel, row by row from the top).
    let masks: [[UInt8]]
    /// Whether Vision found them, rather than the plain-background keying (the Simulator, or Vision finding nothing).
    var isFromVision = false
    /// Per mask, the pixels the plain-background repair added to Vision's own (`SubjectMask.repaired`); empty when
    /// nothing was repaired.
    var repairAdded: [Int] = []

    /// Below this share of the tagger's box overlapping it (intersection over union), no instance is the piece.
    private static let leastOverlap = 0.05
    /// How much being off center counts against a thing's size: one at a corner weighs about half as much.
    private static let centerWeight = 0.5

    static func none(width: Int, height: Int) -> SubjectInstances {
        SubjectInstances(width: width, height: height, masks: [])
    }

    var isEmpty: Bool {
        masks.isEmpty
    }

    func mask(_ index: Int) -> [Float] {
        masks[index].map { Float($0) / 255 }
    }

    /// Everything lifted, together: what the tagger sees, so it can tell which thing is the piece.
    var union: [Float] {
        guard let first = masks.first else { return [] }
        var union = first
        for mask in masks.dropFirst() {
            for index in mask.indices where mask[index] > union[index] {
                union[index] = mask[index]
            }
        }
        return union.map { Float($0) / 255 }
    }

    /// Before the tagger has answered: the largest thing, counted less the farther it is from the middle.
    var mostLikelyItem: Int? {
        let center = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
        let halfDiagonal = hypot(center.x, center.y)
        return masks.indices.max { first, second in
            score(first, center: center, halfDiagonal: halfDiagonal)
                < score(second, center: center, halfDiagonal: halfDiagonal)
        }
    }

    /// Before the tagger has answered (or with Claude off): the likeliest thing, with anything that looks like more
    /// of it, at least half its size and no further from it than its own width, so both shoes of a pair are kept.
    /// The feet of whoever took the photo, a bra in a corner, are smaller or further off.
    var likelyPiece: [Int] {
        guard let likely = mostLikelyItem else { return [] }
        let shapes = masks.indices.map(shape(of:))
        let main = shapes[likely]
        return masks.indices.filter { index in
            let other = shapes[index]
            let gapX = max(0, max(other.bounds.minX - main.bounds.maxX, main.bounds.minX - other.bounds.maxX))
            let gapY = max(0, max(other.bounds.minY - main.bounds.maxY, main.bounds.minY - other.bounds.maxY))
            return index == likely
                ||
                (Double(other.area) >= Self.companionSize * Double(main.area) && max(gapX, gapY) <= main.bounds
                    .width)
        }
    }

    /// A thing at least this share of the likeliest one's size can be more of the piece.
    private static let companionSize = 0.5

    private func shape(of index: Int) -> (area: Int, bounds: CGRect) {
        var (area, minX, minY, maxX, maxY) = (0, Int.max, Int.max, -1, -1)
        for (pixel, value) in masks[index].enumerated() where value > 127 {
            let x = pixel % width, y = pixel / width
            area += 1
            (minX, minY, maxX, maxY) = (min(minX, x), min(minY, y), max(maxX, x), max(maxY, y))
        }
        guard area > 0 else { return (0, .null) }
        return (area, CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }

    private func score(_ index: Int, center: CGPoint, halfDiagonal: Double) -> Double {
        var (count, sumX, sumY) = (0, 0, 0)
        for (pixel, value) in masks[index].enumerated() where value > 127 {
            count += 1
            sumX += pixel % width
            sumY += pixel / width
        }
        guard count > 0, halfDiagonal > 0 else { return 0 }
        let distance = hypot(Double(sumX) / Double(count) - center.x, Double(sumY) / Double(count) - center.y)
        return Double(count) * (1 - Self.centerWeight * min(1, distance / halfDiagonal))
    }

    /// The thing that best fills the tagger's box (`rect`, in the photo's pixels), or nil when none overlaps it.
    func best(for rect: CGRect) -> Int? {
        let overlaps = masks.indices.map { overlap(of: $0, with: rect) }
        guard let best = overlaps.indices.max(by: { overlaps[$0] < overlaps[$1] }),
              overlaps[best] >= Self.leastOverlap
        else { return nil }
        return best
    }

    /// Intersection over union of a mask and a box.
    private func overlap(of index: Int, with rect: CGRect) -> Double {
        let box = PixelBox(rect, width: width, height: height)
        var (inside, total) = (0, 0)
        for (pixel, value) in masks[index].enumerated() where value > 127 {
            total += 1
            if box.contains(pixel % width, pixel / width) {
                inside += 1
            }
        }
        let union = Double(total + box.area - inside)
        return union > 0 ? Double(inside) / union : 0
    }

    /// A thing with at least this share of itself inside the tagger's box is part of the piece.
    private static let mostlyInside = 0.5

    /// The things that make up the piece in the tagger's box: every one mostly inside it, so both shoes of a pair (or
    /// a piece Vision split) are kept, and nothing mostly outside it. When nothing is mostly inside (a top worn by a
    /// person, who reaches far beyond the top's box), the one that best fills the box. Empty when nothing overlaps it.
    func pieces(in rect: CGRect) -> [Int] {
        let box = PixelBox(rect, width: width, height: height)
        let inside = masks.indices.filter { index in
            var (within, total) = (0, 0)
            for (pixel, value) in masks[index].enumerated() where value > 127 {
                total += 1
                if box.contains(pixel % width, pixel / width) {
                    within += 1
                }
            }
            return total > 0 && Double(within) >= Self.mostlyInside * Double(total)
        }
        if !inside.isEmpty {
            return inside
        }
        return best(for: rect).map { [$0] } ?? []
    }

    /// The things at `indices` together, 0...1 per pixel.
    func union(of indices: [Int]) -> [Float] {
        SubjectInstances(width: width, height: height, masks: indices.map { masks[$0] }).union
    }

    /// The share of the photo a thing covers.
    func share(of index: Int) -> Double {
        Double(masks[index].count { $0 > 127 }) / Double(max(1, width * height))
    }

    /// How much of the box (`rect`) the mask covers: high for a cutout that found the whole piece, low when the piece
    /// blends into what it lies on (a cream jacket on a white sheet) and only part of it was lifted.
    static func coverage(of alpha: [Float], in rect: CGRect, width: Int, height: Int) -> Double {
        let box = PixelBox(rect, width: width, height: height)
        guard box.area > 0 else { return 0 }
        var inside = 0
        for y in box.y0 ..< box.y1 {
            for x in box.x0 ..< box.x1 where alpha[y * width + x] > 0.5 {
                inside += 1
            }
        }
        return Double(inside) / Double(box.area)
    }

    /// The share of the things at `indices` that the repair added rather than Vision found.
    func repairedShare(of indices: [Int]) -> Double {
        guard repairAdded.count == masks.count else { return 0 }
        let added = indices.reduce(0) { $0 + repairAdded[$1] }
        let lifted = indices.reduce(0) { total, index in total + masks[index].count { $0 > 127 } }
        return lifted > 0 ? Double(added) / Double(lifted) : 0
    }

    /// How much of each of the frame's four edges `alpha` touches, 0...1 each: a piece cut off by the frame runs
    /// along one, while a sleeve's tip only touches it.
    static func edgeContact(of alpha: [Float], width: Int, height: Int) -> [Double] {
        let edges = [
            Array(0 ..< width),
            (0 ..< width).map { (height - 1) * width + $0 },
            (0 ..< height).map { $0 * width },
            (0 ..< height).map { $0 * width + width - 1 },
        ]
        return edges.map { edge in Double(edge.count { alpha[$0] >= 0.5 }) / Double(max(1, edge.count)) }
    }

    /// `alpha` with everything outside the box cleared.
    static func restricted(_ alpha: [Float], to rect: CGRect, width: Int, height: Int) -> [Float] {
        let box = PixelBox(rect, width: width, height: height)
        return alpha.indices.map { box.contains($0 % width, $0 / width) ? alpha[$0] : 0 }
    }
}

/// A rectangle of whole pixels inside a photo.
private struct PixelBox {
    let x0: Int, y0: Int, x1: Int, y1: Int

    init(_ rect: CGRect, width: Int, height: Int) {
        let clipped = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        if clipped.isNull {
            (x0, y0, x1, y1) = (0, 0, 0, 0)
        } else {
            (x0, y0) = (Int(clipped.minX), Int(clipped.minY))
            (x1, y1) = (Int(clipped.maxX), Int(clipped.maxY))
        }
    }

    var area: Int {
        (x1 - x0) * (y1 - y0)
    }

    func contains(_ x: Int, _ y: Int) -> Bool {
        (x0 ..< x1).contains(x) && (y0 ..< y1).contains(y)
    }
}

/// How far a piece leans from upright, read from its outline: the axis it's longest along. A shirt shot a little
/// crooked is turned straight; a crumpled jacket, with no clear axis, and a piece laid out diagonally on purpose are
/// left as they are.
enum SubjectTilt {
    /// Only a lean this small (degrees) is a crooked photo; more than this, it was laid that way.
    static let largest = 15.0
    /// Smaller than this isn't worth resampling the image for.
    private static let smallest = 0.5
    /// How much longer than wide the outline must be (ratio of its second moments) for its axis to mean anything.
    private static let leastElongation = 1.3

    /// Degrees the piece leans from upright, clockwise on screen; nil when it's straight, has no clear axis, or leans
    /// more than `largest`.
    static func degrees(of alpha: [Float], width: Int) -> Double? {
        var (count, sumX, sumY) = (0.0, 0.0, 0.0)
        for (index, value) in alpha.enumerated() where value > 0.5 {
            count += 1
            sumX += Double(index % width)
            sumY += Double(index / width)
        }
        guard count > 0 else { return nil }
        let (meanX, meanY) = (sumX / count, sumY / count)
        var (xx, yy, xy) = (0.0, 0.0, 0.0)
        for (index, value) in alpha.enumerated() where value > 0.5 {
            let dx = Double(index % width) - meanX, dy = Double(index / width) - meanY
            xx += dx * dx
            yy += dy * dy
            xy += dx * dy
        }
        let spread = hypot(xx - yy, 2 * xy) / 2
        let (major, minor) = ((xx + yy) / 2 + spread, (xx + yy) / 2 - spread)
        guard minor > 0, major / minor >= leastElongation else { return nil }
        // The major axis's angle from the x-axis; with y pointing down, positive is clockwise on screen.
        let axis = atan2(2 * xy, xx - yy) / 2 * 180 / .pi
        let lean = axis - 90 * (axis / 90).rounded()
        return abs(lean) >= smallest && abs(lean) <= largest ? lean : nil
    }
}
