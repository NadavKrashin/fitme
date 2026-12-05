import CoreGraphics
import Foundation
import os
import Vision

/// Finding the things in a photo: Vision's instances, mended on a plain background; or without Vision, what a plain
/// background shows.
extension ImagePipeline {
    /// The things in the photo: Vision's instances, each mended where a plain background shows what Vision missed
    /// (`SubjectMask.repaired`); or where Vision isn't there (the Simulator) or finds nothing, the separate things a
    /// plain background shows (`SubjectMask.parts`, with `fallback`): `.photo` for a photo someone took, `.studio` for
    /// a studio drawing.
    static func lift(
        from image: CGImage,
        bitmap: SubjectMask.Bitmap,
        fallback: SubjectMask.Keying
    ) -> SubjectInstances {
        instances(vision: visionMasks(of: image), bitmap: bitmap, fallback: fallback)
    }

    /// `vision`'s masks (a byte a pixel) mended, or the plain background's parts found with `fallback` when there are
    /// none.
    ///
    /// Vision's masks are mended with `.photo` for a studio drawing too. Its tolerance (40) keeps open an opening that
    /// only shaded background shows through (a buckle's, #DFDFDF on white), which Vision left open and the studio
    /// tolerance (24) would fill; its shadow depth (80) keeps the shadow drawn beside a piece out. The stricter keying
    /// isn't needed here: light pieces are drawn on gray, and a 184 piece stands 56 clear of #808080.
    static func instances(
        vision: [[UInt8]],
        bitmap: SubjectMask.Bitmap,
        fallback: SubjectMask.Keying
    ) -> SubjectInstances {
        let usable = vision.filter { $0.count == bitmap.width * bitmap.height }
        let found = SubjectMask.repaired(usable, photo: bitmap, keying: .photo)
        guard found.isEmpty else {
            // What the repair added to each, counted: a close-up is kept to send by hand only if Vision itself found
            // most of it, never a mat or floor the repair joined to the piece.
            let added = zip(usable, found).map { vision, mended in
                zip(vision, mended).count { $0.0 <= 127 && $0.1 > 127 }
            }
            return SubjectInstances(
                width: bitmap.width,
                height: bitmap.height,
                masks: found,
                isFromVision: true,
                repairAdded: added
            )
        }
        let parts = SubjectMask.parts(onPlainBackground: bitmap, keying: fallback)
        return SubjectInstances(width: bitmap.width, height: bitmap.height, masks: parts)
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

    /// What was lifted in the tagger's box (in the photo's pixels): the things that make up the piece, all of them and
    /// kept to the box, how much of the box they cover, and how much of them lies outside it. The ingestion runner
    /// reports the same numbers.
    struct BoxLift {
        /// The things (`SubjectInstances` indices) that make up the piece.
        let pieces: [Int]
        let union: [Float]
        let alpha: [Float]
        let coverage: Double
        let spill: Double

        /// Nil when the box misses everything that was lifted.
        init?(in box: CGRect, of instances: SubjectInstances) {
            pieces = instances.pieces(in: box)
            guard !pieces.isEmpty else { return nil }
            let (width, height) = (instances.width, instances.height)
            union = instances.union(of: pieces)
            alpha = SubjectInstances.restricted(union, to: box, width: width, height: height)
            coverage = SubjectInstances.coverage(of: alpha, in: box, width: width, height: height)
            let lifted = Double(union.count { $0 >= 0.5 })
            spill = lifted > 0 ? 1 - Double(alpha.count { $0 >= 0.5 }) / lifted : 0
        }
    }
}
