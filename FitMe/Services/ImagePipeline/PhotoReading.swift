import CoreGraphics
import Foundation

/// What the phone found in a photo, kept between reading it and cropping it to the tagger's box.
struct PhotoReading: Sendable {
    let correction: PhotoCorrection
    let instances: SubjectInstances
    /// The instances taken for the piece before the tagger answered (`SubjectInstances.likelyPiece`).
    let likelyPiece: [Int]
    /// The square of the photo (in its pixels, from the top left) that the tagging image shows.
    let taggingFrame: CGRect
    /// How the light was read, for the ingestion runner's report.
    var light: PhotoCorrection.Reading?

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
