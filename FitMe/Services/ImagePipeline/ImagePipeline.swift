import CoreGraphics
import FitEngine
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers
import Vision

/// Everything derived from one item photo.
struct ProcessedPhoto: Sendable {
    /// The original photo, oriented and downscaled, kept for re-tagging later.
    let photoJPEG: Data
    /// The item alone on a transparent square, white-balanced and straightened: what the closet and collages show.
    let cutoutPNG: Data
    /// Everything lifted from the photo on white, sized for the tagging model.
    let taggingJPEG: Data
    let colors: [ItemColor]
    /// False when subject lift failed and the images contain the original background.
    let hasCutout: Bool
    /// What a studio photo is drawn from: the piece cut out on a plain background, or the corrected photo cropped
    /// around it when the cutout missed much of it. Never the whole scene. Nil when the piece couldn't be found.
    var studioSource: Data?
    /// True when `studioSource` is the photo cropped around the piece rather than the piece cut out.
    var studioSourceIsCrop = false
    /// How the photo was read, so a crop to the tagger's box can pick out the piece. Nil from test fakes.
    var reading: PhotoReading?
}

/// What the phone found in a photo, kept between reading it and cropping it to the tagger's box.
struct PhotoReading: Sendable {
    let correction: PhotoCorrection
    let instances: SubjectInstances
    /// The instances taken for the piece before the tagger answered (`SubjectInstances.likelyPiece`).
    let likelyPiece: [Int]
    /// The square of the photo (in its pixels, from the top left) that the tagging image shows.
    let taggingFrame: CGRect

    /// The tagger's box in the photo's pixels, with `margin` (a share of the tagging square) around it so a slightly
    /// tight box never clips the piece.
    func photoRect(for box: ItemBox, margin: Double) -> CGRect {
        let scale = Double(ItemBox.scale)
        let pad = margin * taggingFrame.width
        let x0 = taggingFrame.minX + Double(box.x0) / scale * taggingFrame.width - pad
        let y0 = taggingFrame.minY + Double(box.y0) / scale * taggingFrame.height - pad
        let x1 = taggingFrame.minX + Double(box.x1) / scale * taggingFrame.width + pad
        let y1 = taggingFrame.minY + Double(box.y1) / scale * taggingFrame.height + pad
        let photo = CGRect(x: 0, y: 0, width: instances.width, height: instances.height)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).intersection(photo).integral
    }
}

protocol PhotoProcessing: Sendable {
    func process(_ imageData: Data) async throws -> ProcessedPhoto
    /// Picks out the piece in the item's box, crops the cutout to it, turns it upright and re-measures its colors.
    /// `box` is relative to `taggingJPEG`.
    func crop(_ photo: ProcessedPhoto, to box: ItemBox, turn: QuarterTurn) async throws -> ProcessedPhoto
    /// Cuts the piece out of a studio photo and squares it like any cutout, after checking it still shows the piece
    /// in `reference`. Throws `StudioPhotoError` when it doesn't.
    func studioCutout(from image: Data, against reference: StudioReference) async throws -> Data
}

enum ImagePipelineError: Error {
    case unreadableImage
    case encodingFailed
}

struct ImagePipeline: PhotoProcessing {
    private static let photoMaxPixels = 1600
    static let cutoutSide = 512
    private static let taggingSide = 1024
    /// The long side of what a studio photo is drawn from, and of a studio photo as read back.
    static let studioSide = 1024
    /// Pixels sampled for color extraction: plenty for k-means, cheap to cluster.
    private static let colorSampleSide = 64
    /// Share of each side left empty around the item.
    private static let padding = 0.06
    /// Extra room around the model's box, as a share of the side, so a slightly tight box never clips the item.
    private static let boxMargin = 0.03
    /// Where the light is read when nothing was lifted: a band around the border, as a share of the shorter side.
    private static let borderBand = 0.08
    /// A cutout covering less of the tagger's box than this missed much of the piece (a cream jacket on a white
    /// sheet): the redraw starts from the photo cropped to the box instead. A jacket and a sweatshirt cut out well on a
    /// bed covered 0.51 and 0.63 of theirs.
    private static let leastCoverage = 0.3
    /// What was lifted is the surface under the piece, not the piece, when it covers more than this of the box...
    private static let surfaceCoverage = 0.8
    /// ...and has at least this share of itself outside it. Vision lifted the white bed with the cream shearling: 0.85
    /// of the box covered, 0.15 of the bed outside it (the generous box holds most of the bed). A pouch or a folded
    /// sweater fills its own box too, but nothing of it lies outside (the jacket, sweatshirt and a filled box measured
    /// 0.00 to 0.002), and its cutout is kept.
    private static let surfaceSpill = 0.1
    /// A crop keeping more than this share of the photo isn't a crop: it's the whole frame (a box over all of it comes
    /// to about 1.0 with its margin), and would send the scene rather than the piece close up. A piece big in the
    /// frame still counts as close up, with what's around it: Nadav's cream shearling crops to 0.70 of its photo, and
    /// he agreed to that being sent.
    private static let largestCrop = 0.85
    /// Lifted things covering more than this share of the photo have the surface under the piece in them.
    private static let mostLifted = 0.5
    /// Vision rarely finds more; a cluttered photo isn't worth a mask per thing in it.
    private static let maxInstances = 8

    /// Vision and image encoding are slow and synchronous: keep them off the main actor.
    @concurrent
    func process(_ imageData: Data) async throws -> ProcessedPhoto {
        let photo = try Self.orientedImage(from: imageData, maxPixels: Self.photoMaxPixels)
        guard let bitmap = SubjectMask.Bitmap(photo) else { throw ImagePipelineError.unreadableImage }
        let instances = Self.lift(from: photo, bitmap: bitmap, fallback: .photo)
        let union = instances.union
        let background = Self.lightReference(union: union, width: bitmap.width, height: bitmap.height)
        let correction = PhotoCorrection.estimate(for: bitmap, background: background)
        let corrected = correction.applied(to: bitmap)
        // The tagger sees everything lifted, so it can say which thing is the piece.
        let everything = instances.isEmpty ? nil : SubjectMask.cutout(corrected, alpha: union)
        let shown = try everything ?? (
            Self.image(of: corrected),
            CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        )
        let reading = PhotoReading(
            correction: correction,
            instances: instances,
            likelyPiece: instances.likelyPiece,
            taggingFrame: Self.squareFrame(around: shown.bounds)
        )
        guard let piece = try Self.piece(of: corrected, reading: reading, boxes: nil, turn: .upright) else {
            throw ImagePipelineError.encodingFailed
        }
        return try ProcessedPhoto(
            photoJPEG: Self.encode(photo, as: .jpeg),
            cutoutPNG: Self.encode(Self.squared(piece.image, side: Self.cutoutSide, background: nil), as: .png),
            taggingJPEG: Self.encode(Self.squared(shown.image, side: Self.taggingSide, background: .white), as: .jpeg),
            colors: piece.colors,
            hasCutout: piece.isCutOut,
            studioSource: piece.studioSource,
            studioSourceIsCrop: piece.studioSourceIsCrop,
            reading: reading
        )
    }

    @concurrent
    func crop(_ photo: ProcessedPhoto, to box: ItemBox, turn: QuarterTurn) async throws -> ProcessedPhoto {
        guard let reading = photo.reading else { return photo }
        guard let bitmap = try SubjectMask.Bitmap(Self.decode(photo.photoJPEG)),
              bitmap.width == reading.instances.width, bitmap.height == reading.instances.height
        else { throw ImagePipelineError.unreadableImage }
        let corrected = reading.correction.applied(to: bitmap)
        // The phone's version keeps a margin so a slightly tight box never clips the piece; what's sent doesn't.
        let boxes = (
            shown: reading.photoRect(for: box, margin: Self.boxMargin),
            sent: reading.photoRect(for: box, margin: 0)
        )
        // A box that misses the piece entirely would leave nothing; keep the uncropped result instead.
        guard let piece = try Self.piece(of: corrected, reading: reading, boxes: boxes, turn: turn)
        else { return photo }
        return try ProcessedPhoto(
            photoJPEG: photo.photoJPEG,
            cutoutPNG: Self.encode(Self.squared(piece.image, side: Self.cutoutSide, background: nil), as: .png),
            taggingJPEG: photo.taggingJPEG,
            colors: piece.colors,
            hasCutout: piece.isCutOut,
            studioSource: piece.studioSource,
            studioSourceIsCrop: piece.studioSourceIsCrop,
            reading: reading
        )
    }

    // MARK: The piece

    /// The tagger's box in the photo's pixels: with a margin for the phone's version, as it is for the studio source.
    private typealias PieceBoxes = (shown: CGRect, sent: CGRect)

    private struct Piece {
        let image: CGImage
        let isCutOut: Bool
        let colors: [ItemColor]
        let studioSource: Data?
        /// True when `studioSource` is the photo cropped to the box, not the piece cut out.
        var studioSourceIsCrop = false
    }

    /// The piece in the corrected photo.
    ///
    /// Before the tagger has answered (`boxes` nil): the likeliest lifted thing, and nothing to redraw from, since
    /// that thing may be the person wearing it or the bed under it. With the tagger's box (in the photo's pixels): the
    /// lifted things that make up the piece, kept to the box, turned upright (`turn`) and straightened; the photo
    /// cropped to the box instead when they fill it and spill well past it, which means the bed came along. Nil when
    /// the box misses everything that was lifted. The studio source is kept to the box without its margin.
    private static func piece(
        of corrected: SubjectMask.Bitmap,
        reading: PhotoReading,
        boxes: PieceBoxes?,
        turn: QuarterTurn
    ) throws -> Piece? {
        let (width, height) = (corrected.width, corrected.height)
        let photo = try image(of: corrected)
        let instances = reading.instances
        guard let boxes else {
            guard !reading.likelyPiece.isEmpty else { return try uncut(photo, boxes: nil, turn: .upright) }
            let alpha = instances.union(of: reading.likelyPiece)
            // Something covering most of the photo is likely what the piece lies on: not a crooked piece to turn.
            let straightens = Double(alpha.count { $0 >= 0.5 }) <= mostLifted * Double(alpha.count)
            return try cutOut(alpha, from: corrected, turn: .upright, straightens: straightens)
                .map { Piece(image: $0.image, isCutOut: true, colors: $0.colors, studioSource: nil) }
        }
        let box = boxes.shown
        guard !instances.isEmpty else { return try uncut(photo, boxes: boxes, turn: turn) }
        let found = instances.pieces(in: box)
        guard !found.isEmpty else { return nil }
        let union = instances.union(of: found)
        let alpha = SubjectInstances.restricted(union, to: box, width: width, height: height)
        let coverage = SubjectInstances.coverage(of: alpha, in: box, width: width, height: height)
        let lifted = Double(union.count { $0 >= 0.5 })
        let spill = lifted > 0 ? 1 - Double(alpha.count { $0 >= 0.5 }) / lifted : 0
        if coverage > surfaceCoverage, spill >= surfaceSpill {
            return try uncut(photo, boxes: boxes, turn: turn)
        }
        guard let piece = try cutOut(alpha, from: corrected, turn: turn, straightens: true) else { return nil }
        // A box over nearly the whole frame doesn't isolate the piece: what was lifted there may be the surface it lies
        // on, or the whole person wearing it, face included. Nothing is sent, cut out or cropped.
        // Measured on the box with its margin, the larger: what's sent is within it.
        guard isolates(box, in: photo), !boxes.sent.isEmpty else {
            return Piece(image: piece.image, isCutOut: true, colors: piece.colors, studioSource: nil)
        }
        if coverage < leastCoverage {
            return try Piece(
                image: piece.image,
                isCutOut: true,
                colors: piece.colors,
                studioSource: photoCrop(of: photo, to: boxes.sent, turn: turn),
                studioSourceIsCrop: true
            )
        }
        let sent = try cutOut(
            SubjectInstances.restricted(union, to: boxes.sent, width: width, height: height),
            from: corrected,
            turn: turn,
            straightens: true
        )
        let background = StudioBackground.choose(for: piece.colors).color
        return try Piece(
            image: piece.image,
            isCutOut: true,
            colors: piece.colors,
            studioSource: sent
                .map { try encode(squared($0.image, side: studioSide, background: background), as: .jpeg) }
        )
    }

    /// Whether the box isolates the piece, rather than holding most of the scene (`largestCrop`). Every studio source,
    /// cut out or cropped, needs it.
    private static func isolates(_ box: CGRect, in photo: CGImage) -> Bool {
        box.width * box.height <= largestCrop * Double(photo.width * photo.height)
    }

    /// The photo itself, or the part of it in the tagger's box (turned upright), when there's no cutout to show.
    private static func uncut(_ photo: CGImage, boxes: PieceBoxes?, turn: QuarterTurn) throws -> Piece {
        let region = try boxes.flatMap { photo.cropping(to: $0.shown) }.map { try turned($0, by: turn) } ?? photo
        return try Piece(
            image: region,
            isCutOut: false,
            colors: ColorExtractor.dominantColors(in: samplePixels(of: region, onlyOpaque: false)),
            studioSource: boxes.flatMap { isolates($0.shown, in: photo) && !$0.sent.isEmpty ? $0.sent : nil }
                .map { try photoCrop(of: photo, to: $0, turn: turn) },
            studioSourceIsCrop: true
        )
    }

    /// The photo with `alpha` as its transparency, cropped to the piece, turned upright and, when `straightens`,
    /// straightened; with its colors. Nil when nothing is visible.
    private static func cutOut(
        _ alpha: [Float],
        from corrected: SubjectMask.Bitmap,
        turn: QuarterTurn,
        straightens: Bool
    ) throws -> (image: CGImage, colors: [ItemColor])? {
        guard let lifted = SubjectMask.cutout(corrected, alpha: alpha) else { return nil }
        // A turn by quarters keeps a lean's angle, so the lean measured before turning still applies after.
        let upright = try turned(lifted.image, by: turn)
        let lean = straightens ? SubjectTilt.degrees(of: alpha, width: corrected.width) : nil
        let image = try lean.map { try straightened(upright, by: $0) } ?? upright
        return (image, ColorExtractor.dominantColors(in: samplePixels(of: image, onlyOpaque: true)))
    }

    /// The things in the photo: Vision's instances, each mended where a plain background shows what Vision missed
    /// (`SubjectMask.repaired`); or where Vision isn't there (the Simulator) or finds nothing, the separate things a
    /// plain background shows (`SubjectMask.parts`).
    static func lift(
        from image: CGImage,
        bitmap: SubjectMask.Bitmap,
        fallback: SubjectMask.Keying
    ) -> SubjectInstances {
        let vision = visionMasks(of: image).filter { $0.count == bitmap.width * bitmap.height }
        let found = SubjectMask.repaired(vision, photo: bitmap)
        let masks = found.isEmpty ? SubjectMask.parts(onPlainBackground: bitmap, keying: fallback) : found
        return SubjectInstances(width: bitmap.width, height: bitmap.height, masks: masks)
    }

    /// One mask per thing Vision lifts, or none when it can't (e.g. the Simulator, which lacks the model).
    private static func visionMasks(of image: CGImage) -> [[UInt8]] {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return [] }
            // Each instance's float buffer is let go as soon as it's read into bytes.
            return try observation.allInstances.prefix(maxInstances).compactMap { instance in
                try autoreleasepool {
                    let buffer = try observation.generateScaledMaskForImage(
                        forInstances: IndexSet(integer: instance),
                        from: handler
                    )
                    return SubjectMask.alpha(of: buffer)
                }
            }
        } catch {
            Logger.imagePipeline.notice("Subject lift unavailable: \(String(describing: error))")
            return []
        }
    }

    /// Where the light is read: what wasn't lifted. When nothing was, a band around the border. When most of the
    /// photo was, Vision took the bed along with the piece on it (a cream jacket on a white sheet), and the bed is the
    /// best reference there is: the whole photo, whose whitest part is the sheet.
    private static func lightReference(union: [Float], width: Int, height: Int) -> [Bool] {
        guard !union.isEmpty else { return border(width: width, height: height) }
        let lifted = union.count { $0 >= 0.5 }
        guard Double(lifted) <= mostLifted * Double(union.count) else {
            return [Bool](repeating: true, count: union.count)
        }
        return union.map { $0 < 0.5 }
    }

    /// A band around the photo's border.
    private static func border(width: Int, height: Int) -> [Bool] {
        let band = max(1, Int(Double(min(width, height)) * borderBand))
        return (0 ..< width * height).map { index in
            let x = index % width, y = index / width
            return x < band || y < band || x >= width - band || y >= height - band
        }
    }

    // MARK: Images

    /// The square of the photo that `squared` shows when it fits `bounds` (a part of the photo) into a square.
    static func squareFrame(around bounds: CGRect) -> CGRect {
        let side = max(bounds.width, bounds.height) / (1 - 2 * padding)
        return CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImagePipelineError.unreadableImage }
        return image
    }

    private static func image(of bitmap: SubjectMask.Bitmap) throws -> CGImage {
        guard let image = bitmap.image else { throw ImagePipelineError.encodingFailed }
        return image
    }

    /// Decodes with EXIF orientation applied, downscaled so the long edge is at most `maxPixels`.
    static func orientedImage(from data: Data, maxPixels: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw ImagePipelineError.unreadableImage }
        return image
    }

    /// Fits the image, centered with padding, into a square canvas.
    static func squared(_ image: CGImage, side: Int, background: CGColor?) throws -> CGImage {
        guard let context = rgbaContext(width: side, height: side) else { throw ImagePipelineError.encodingFailed }
        if let background {
            context.setFillColor(background)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        let available = Double(side) * (1 - 2 * padding)
        let scale = available / Double(max(image.width, image.height))
        let width = Double(image.width) * scale
        let height = Double(image.height) * scale
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: (Double(side) - width) / 2,
            y: (Double(side) - height) / 2,
            width: width,
            height: height
        ))
        guard let result = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        return result
    }

    /// Downsampled pixels for color extraction. With a cutout, only the item's (opaque) pixels count; without one,
    /// the central area stands in for the item.
    static func samplePixels(of image: CGImage, onlyOpaque: Bool, side: Int = colorSampleSide) -> [RGB] {
        guard let context = rgbaContext(width: side, height: side) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return [] }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        var pixels: [RGB] = []
        let center = (side / 4) ..< (side * 3 / 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let offset = (y * side + x) * 4
                let alpha = Double(bytes[offset + 3]) / 255
                let include = onlyOpaque ? alpha > 0.9 : (center.contains(x) && center.contains(y))
                guard include, alpha > 0 else { continue }
                // Premultiplied: divide alpha back out.
                pixels.append(RGB(
                    r: Double(bytes[offset]) / 255 / alpha,
                    g: Double(bytes[offset + 1]) / 255 / alpha,
                    b: Double(bytes[offset + 2]) / 255 / alpha
                ))
            }
        }
        return pixels
    }

    /// `quality` is for lossy types: 0 is the smallest file, 1 the best image.
    static func encode(_ image: CGImage, as type: UTType, quality: Double = 0.85) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ImagePipelineError.encodingFailed
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagePipelineError.encodingFailed }
        return data as Data
    }

    static func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}

private extension CGColor {
    static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
}
