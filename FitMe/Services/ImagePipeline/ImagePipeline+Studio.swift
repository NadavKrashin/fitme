import CoreGraphics
import FitEngine
import Foundation
import os

/// What a studio drawing's colors are compared with, for the log (`StudioFidelity.addsColor`).
enum StudioReference: Sendable, Equatable {
    /// The phone's cutout (PNG): the piece's own pixels.
    case piece(Data)
    /// The photo cropped around the piece (JPEG), with what it lies on.
    case crop(Data)
}

/// A studio drawing read back: what its check measured on the way, and the piece cut out of it or why there is
/// none. `studioCutout` is this; the ingestion runner reports the measurements of the same pass.
struct StudioReading {
    /// What the check had measured when it finished or stopped.
    struct Measured {
        /// The drawing's border, when it could be measured.
        var border: SubjectMask.Border?
        /// The phone version's colors and the drawn piece's, when a piece was cut out. The phone's are nil when its
        /// version couldn't be read.
        var palettes: (phone: [ItemColor]?, studio: [ItemColor])?
        /// `StudioFidelity.addsColor` on those: measured and logged, never acted on.
        var addsColor: Bool?
    }

    let measured: Measured
    /// The piece, squared like any cutout (PNG); or why there's none: a `StudioPhotoError`, or an unreadable image.
    let cutout: Result<Data, any Error>
}

/// Reading a studio photo back: the piece cut out of what was drawn on the background asked for. Whether it's the same
/// piece was judged before, by the proxy (`StudioDrawing.accepted`).
extension ImagePipeline {
    /// The colors compared look for small clusters (a logo), so they're sampled more finely than color measuring does.
    private static let fidelitySampleSide = 96

    @concurrent
    func studioCutout(
        from image: Data,
        against reference: StudioReference,
        background: StudioBackground
    ) async throws -> Data {
        try Self.readStudio(image, against: reference, background: background).cutout.get()
    }

    @concurrent
    func colors(ofCutout cutout: Data) async -> [ItemColor] {
        Self.colors(ofCutout: cutout)
    }

    /// With the sampler and extractor a phone cutout's colors are measured with (`cutOut`), so a studio photo's
    /// colors read like any piece's.
    static func colors(ofCutout cutout: Data) -> [ItemColor] {
        do {
            return try ColorExtractor.dominantColors(in: samplePixels(of: decode(cutout), onlyOpaque: true))
        } catch {
            Logger.studio.error("A studio photo couldn't be read to measure its colors: \(String(describing: error))")
            return []
        }
    }

    static func readStudio(
        _ image: Data,
        against reference: StudioReference,
        background: StudioBackground
    ) -> StudioReading {
        var measured = StudioReading.Measured()
        let cutout = Result { try cutOut(image, against: reference, background: background, measuring: &measured) }
        return StudioReading(measured: measured, cutout: cutout)
    }

    /// The piece cut out of the drawing and checked, with what's measured put in `measured` as it goes.
    private static func cutOut(
        _ image: Data,
        against reference: StudioReference,
        background: StudioBackground,
        measuring measured: inout StudioReading.Measured
    ) throws -> Data {
        let drawn = try orientedImage(from: image, maxPixels: studioSide)
        guard let bitmap = SubjectMask.Bitmap(drawn) else { throw ImagePipelineError.unreadableImage }
        // Checked before anything is cut out, on either path (Vision or the plain-background keying): a piece drawn on
        // another background than the one chosen for it loses its light or dark parts to that background. Fails
        // closed; the phone's version stays.
        let border = SubjectMask.border(of: bitmap, tolerance: StudioBackground.borderSpread)
        measured.border = border
        log(border, reference: reference, background: background)
        guard let border, background.isDrawn(on: border) else { throw StudioPhotoError.backgroundChanged }
        // A studio photo shows only the piece, so everything on it is the piece: both shoes of a pair. Its background
        // is keyed against the color measured on its border, not the one asked for.
        // Without Vision, the standalone keying closes the light piece's thin cracks as it finds it (`.studio`).
        // Vision's masks aren't closed: Vision doesn't cut creases out by color, and repair only adds, so a narrow
        // opening it left out (a buckle's slit) is real.
        let instances = lift(from: drawn, bitmap: bitmap, fallback: .studio)
        guard !instances.isEmpty, let piece = SubjectMask.cutout(bitmap, alpha: instances.union) else {
            throw StudioPhotoError.noPiece
        }
        let palettes = fidelityPalettes(of: piece.image, against: reference)
        measured.palettes = palettes
        guard !palettes.studio.isEmpty else { throw StudioPhotoError.noPiece }
        // Whether the drawing is the same piece is the judge's call, made before this; the palette check only logs, so
        // a phone version that can't be read leaves it unmeasured rather than failing the drawing. Not compared with
        // an empty palette either: against nothing, every color would count as added.
        if let phone = palettes.phone {
            let addsColor = StudioFidelity.addsColor(phone: phone, studio: palettes.studio)
            measured.addsColor = addsColor
            Logger.studio.notice("Studio drawing adds a color: \(addsColor, privacy: .public) (logged only)")
        }
        return try encode(squared(piece.image, side: cutoutSide, background: nil), as: .png)
    }

    /// The phone version's colors and the drawn piece's, sampled finely enough to find a logo. The phone's are nil,
    /// and logged, when its version can't be read.
    private static func fidelityPalettes(
        of piece: CGImage,
        against reference: StudioReference
    ) -> (phone: [ItemColor]?, studio: [ItemColor]) {
        let side = fidelitySampleSide
        let phone: CGImage?
        do {
            phone = switch reference {
            case let .piece(cutout): try decode(cutout)
            case let .crop(photo): try decode(photo)
            }
        } catch {
            Logger.studio.error("The phone version couldn't be read to compare colors: \(String(describing: error))")
            phone = nil
        }
        return (
            phone.map { StudioFidelity.palette(of: samplePixels(of: $0, onlyOpaque: true, side: side)) },
            StudioFidelity.palette(of: samplePixels(of: piece, onlyOpaque: true, side: side))
        )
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
