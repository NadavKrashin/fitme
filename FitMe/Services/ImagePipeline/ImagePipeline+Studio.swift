import CoreGraphics
import Foundation
import os

/// What a studio photo is checked against.
enum StudioReference: Sendable, Equatable {
    /// The phone's cutout (PNG): the piece's own pixels, so every color of it must be kept.
    case piece(Data)
    /// The photo cropped around the piece (JPEG), with what it lies on: only "nothing was added" can be checked.
    case crop(Data)
}

/// Reading a studio photo back: the piece cut out of what was drawn, and checked against what it was drawn from.
extension ImagePipeline {
    /// The studio check looks for small clusters (a logo), so it samples more finely than color measuring does.
    private static let fidelitySampleSide = 96

    @concurrent
    func studioCutout(
        from image: Data,
        against reference: StudioReference,
        background: StudioBackground
    ) async throws -> Data {
        let drawn = try Self.orientedImage(from: image, maxPixels: Self.studioSide)
        guard let bitmap = SubjectMask.Bitmap(drawn) else { throw ImagePipelineError.unreadableImage }
        // Checked before anything is cut out, on either path (Vision or the plain-background keying): a piece drawn on
        // another background than the one chosen for it loses its light or dark parts to that background. Fails
        // closed; the phone's version stays.
        let border = SubjectMask.border(of: bitmap, tolerance: StudioBackground.borderSpread)
        Self.log(border, reference: reference, background: background)
        guard let border, background.isDrawn(on: border) else { throw StudioPhotoError.backgroundChanged }
        // A studio photo shows only the piece, so everything on it is the piece: both shoes of a pair. Its background
        // is keyed against the color measured on its border, not the one asked for.
        // Without Vision, the standalone keying closes the light piece's thin cracks as it finds it (`.studio`).
        // Vision's masks aren't closed: Vision doesn't cut creases out by color, and repair only adds, so a narrow
        // opening it left out (a buckle's slit) is real.
        let instances = Self.lift(from: drawn, bitmap: bitmap, fallback: .studio)
        guard !instances.isEmpty, let piece = SubjectMask.cutout(bitmap, alpha: instances.union) else {
            throw StudioPhotoError.noPiece
        }
        let side = Self.fidelitySampleSide
        // The phone's cutout holds only the piece's pixels; a crop is an opaque photo, the sheet included.
        let (phone, isCutOut) = switch reference {
        case let .piece(cutout): try (Self.decode(cutout), true)
        case let .crop(photo): try (Self.decode(photo), false)
        }
        if let problem = StudioFidelity.problem(
            phone: StudioFidelity.palette(of: Self.samplePixels(of: phone, onlyOpaque: true, side: side)),
            studio: StudioFidelity.palette(of: Self.samplePixels(of: piece.image, onlyOpaque: true, side: side)),
            phoneIsCutOut: isCutOut
        ) {
            throw StudioPhotoError.colorsChanged(problem)
        }
        return try Self.encode(Self.squared(piece.image, side: Self.cutoutSide, background: nil), as: .png)
    }

    /// What the drawing's border is, against what was asked for: numbers only, never the picture.
    private static func log(
        _ border: SubjectMask.Border?,
        reference: StudioReference,
        background: StudioBackground
    ) {
        guard let border else { return }
        let source = switch reference {
        case .piece: "cutout"
        case .crop: "crop"
        }
        let median = "\(border.red),\(border.green),\(border.blue)"
        let agreement = Int((border.agreement * 100).rounded())
        let line = "source \(source), asked \(background.rawValue), border median \(median), " +
            "\(agreement)% within \(StudioBackground.borderSpread)"
        Logger.studio.notice("Studio drawing: \(line, privacy: .public)")
    }
}
