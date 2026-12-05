import CoreGraphics
import Foundation
import os
import Vision

/// Who Vision's detectors found in a whole photo.
enum PeopleInPhoto: Sendable, Equatable {
    case nobody
    case face
    case human
    /// A detector failed: nobody can be ruled out.
    case unknown
}

/// A piece shot close up: its box covers nearly the whole photo, so nothing is sent on its own. Its cutout may still be
/// kept for the owner to send by hand, with Make a studio photo: their choice, for this one photo, while the cutout is
/// on screen in front of them.
extension ImagePipeline {
    /// A close-up cutout reaching past what would be sent (the box without its margin) by more than this may carry what
    /// it lies on, or a sleeve the upload would cut off: never offered to send. Pieces on a bed spilled 0.00 to 0.002;
    /// the bed lifted with a cream jacket, 0.15.
    private static let closeUpSpill = 0.02
    /// Vision must have found the close-up itself: when the plain-background repair added more than this share of what
    /// was lifted, the repair may have joined a mat or the floor to the piece.
    private static let closeUpRepair = 0.1
    /// A close-up's mask touching an edge along more than this share of it runs along the frame: the piece is cut off.
    private static let closeUpEdge = 0.1

    /// A close-up whose cutout the owner may still send by hand: Vision's own, not the plain-background keying's (which
    /// can take the sheet for the piece) nor much added by its repair (which can join a mat to it); a single thing
    /// Vision lifted (two in the box may be the piece and someone's hand, or two pieces); whole within what would be
    /// sent; covering enough of the box not to need a crop; and with its unclipped mask touching at most one edge of
    /// the frame, briefly (a sleeve's tip), not running along it (a hem cut off by it). A person lifted with the
    /// garment can pass all of this (head and torso touching only the bottom edge), so the photo is also checked for
    /// people (`findPeople`) before anything is kept.
    static func isWholeCloseUp(_ lift: BoxLift, sent: CGRect, of instances: SubjectInstances) -> Bool {
        let (width, height) = (instances.width, instances.height)
        let lifted = lift.union.count { $0 >= 0.5 }
        let inside = SubjectInstances.restricted(lift.union, to: sent, width: width, height: height).count { $0 >= 0.5 }
        let spill = lifted > 0 ? 1 - Double(inside) / Double(lifted) : 1
        let contact = SubjectInstances.edgeContact(of: lift.union, width: width, height: height)
        return instances.isFromVision && lift.pieces.count == 1
            && instances.repairedShare(of: lift.pieces) <= closeUpRepair
            && spill <= closeUpSpill && lift.coverage >= leastCoverage
            && contact.count { $0 > 0 } < 2 && contact.allSatisfy { $0 <= closeUpEdge }
    }

    /// A face, or a person's upper body, anywhere in the whole photo. A veto, not a guarantee: the detectors miss
    /// people (a back turned, a face cropped off), which is why the cutout is still only sent when the owner asks,
    /// having seen it. A detector that fails vetoes too.
    static func peopleSeenByVision(in photo: CGImage) -> PeopleInPhoto {
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = true
        do {
            try VNImageRequestHandler(cgImage: photo).perform([faces, humans])
        } catch {
            Logger.imagePipeline.notice("People detection failed: \(String(describing: error))")
            return .unknown
        }
        return people(faces: faces.results?.count, humans: humans.results?.count)
    }

    /// What the detectors' results say: nobody only when both answered and both found none. A detector that gave no
    /// results at all can't rule anyone out.
    static func people(faces: Int?, humans: Int?) -> PeopleInPhoto {
        if let faces, faces > 0 {
            return .face
        }
        if let humans, humans > 0 {
            return .human
        }
        return faces == nil || humans == nil ? .unknown : .nobody
    }
}
