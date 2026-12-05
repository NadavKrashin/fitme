import Foundation

/// Where a piece's studio photo stands. Stored optional: nil is "not tried", which is what every piece added before
/// studio photos reads as, and a new piece whose photo wasn't sent (studio photos off, or not asked yet).
enum StudioState: String, Codable, Sendable {
    /// Sent to be redrawn; the answer hasn't come back.
    case pending
    /// The studio photo is in `studioCutout`.
    case done
    /// It didn't come back, or came back as a different piece; the phone's photo stays. It can be tried again.
    case failed
    /// Nothing to draw from: the piece couldn't be found in the photo.
    case notEligible
}

/// A draft or a closet piece with a phone photo and, maybe, a studio photo of it. `cutout` is always the one shown
/// (in the closet, collages and the inbox); the other two keep both versions, so the owner can switch.
protocol StudioPhotoHolding: AnyObject {
    var cutout: Data? { get set }
    /// The phone's cutout, kept once a studio photo arrives.
    var originalCutout: Data? { get set }
    var studioCutout: Data? { get set }
    /// What the studio photo is drawn from (`ProcessedPhoto.studioSource`); its fingerprint tells a redraw that
    /// arrives late whether it's still for this photo.
    var studioSource: Data? { get set }
    /// True when `studioSource` is the photo cropped around the piece rather than the piece cut out: then a redraw can
    /// only be checked for added colors (`StudioReference`).
    var studioSourceIsCrop: Bool? { get set }
    /// Tagging's `Neckline` for `studioSource` (its raw value), sent with each drawing of it. Kept as text so a
    /// neckline dropped from the set later reads as nil instead of failing the store.
    var studioNeckline: String? { get set }
    var studioState: StudioState? { get set }
}

extension StudioPhotoHolding {
    var isShowingStudio: Bool {
        studioCutout != nil && cutout == studioCutout
    }

    /// The neckline sent with the studio photo, when tagging read one.
    var neckline: Neckline? {
        studioNeckline.flatMap(Neckline.init(rawValue:))
    }

    /// The phone's cutout: the shown one until a studio photo arrives.
    var phoneCutout: Data? {
        originalCutout ?? cutout
    }

    /// A new phone photo: whatever studio photo there was belongs to the old one, and so does its neckline.
    func startStudio(phoneCutout: Data?, source: Data?, sourceIsCrop: Bool = false, neckline: Neckline? = nil) {
        cutout = phoneCutout
        originalCutout = nil
        studioCutout = nil
        studioSource = source
        studioSourceIsCrop = source == nil ? nil : sourceIsCrop
        studioNeckline = source == nil ? nil : neckline?.rawValue
        studioState = source == nil ? .notEligible : nil
    }

    /// The studio photo arrived and passed its check: shown from now on, with the phone's kept.
    func acceptStudio(_ studio: Data) {
        originalCutout = phoneCutout
        studioCutout = studio
        cutout = studio
        studioState = .done
    }

    /// Switches between the studio photo and the phone's.
    func showStudio(_ shows: Bool) {
        guard let studio = studioCutout, let phone = originalCutout else { return }
        cutout = shows ? studio : phone
    }

    /// Copies every studio field from `other`: a draft becoming a closet piece, or Undo.
    func takeStudio(from other: StudioPhotos) {
        cutout = other.cutout
        originalCutout = other.originalCutout
        studioCutout = other.studioCutout
        studioSource = other.studioSource
        studioSourceIsCrop = other.studioSourceIsCrop
        studioNeckline = other.studioNeckline
        studioState = other.studioState
    }

    var studioPhotos: StudioPhotos {
        StudioPhotos(
            cutout: cutout,
            originalCutout: originalCutout,
            studioCutout: studioCutout,
            studioSource: studioSource,
            studioSourceIsCrop: studioSourceIsCrop,
            studioNeckline: studioNeckline,
            studioState: studioState
        )
    }
}

/// The studio fields as a value: what Undo puts back, and what a draft hands its closet piece.
struct StudioPhotos {
    let cutout: Data?
    let originalCutout: Data?
    let studioCutout: Data?
    let studioSource: Data?
    let studioSourceIsCrop: Bool?
    let studioNeckline: String?
    let studioState: StudioState?
}
