import CoreGraphics
import Foundation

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
    func studioCutout(from image: Data, against reference: StudioReference) async throws -> Data {
        let drawn = try Self.orientedImage(from: image, maxPixels: Self.studioSide)
        guard let bitmap = SubjectMask.Bitmap(drawn) else { throw ImagePipelineError.unreadableImage }
        // A studio photo shows only the piece, so everything on it is the piece: both shoes of a pair.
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
}
