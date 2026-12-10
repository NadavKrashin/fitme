import FitEngine
import Foundation

/// What a piece's studio photo is drawn from, as a draft or closet piece holds it (`StudioPhotoHolding`).
struct StudioSource {
    /// `ProcessedPhoto.studioSource`: the piece cut out, or the photo cropped around it.
    let image: Data
    /// Whether `image` is the photo cropped around the piece rather than the piece cut out.
    let isCrop: Bool
    /// The phone's cutout of the piece: a cut-out source's drawing is measured against it for added colors, which
    /// are only logged.
    let phoneCutout: Data?
    let neckline: Neckline?
}

extension StudioRequest {
    /// The drawing asked for from a piece's studio source, and what it's measured against for added colors when it
    /// comes back (logged only). The app (`StudioPhotoMaker`) and the ingestion runner (`scripts/ingestion-runner`)
    /// both build it here, so the runner sends exactly what the app sends.
    /// - Parameter colors: The piece's measured colors, which choose the background.
    static func prepared(
        from source: StudioSource,
        category: ItemCategory?,
        name: String?,
        colors: [ItemColor],
        stillWanted: @escaping @Sendable () async -> Bool = { true }
    ) -> (request: StudioRequest, reference: StudioReference) {
        let request = StudioRequest(
            sourceJPEG: source.image,
            background: .choose(for: colors),
            category: category,
            name: name.flatMap { $0.isEmpty ? nil : $0 },
            neckline: source.neckline,
            stillWanted: stillWanted
        )
        return (request, reference(for: source))
    }

    /// What a drawing of `source` is measured against for added colors.
    static func reference(for source: StudioSource) -> StudioReference {
        // A crop holds the sheet the piece lies on; a cutout source, only the piece, as the phone cut it out.
        source.isCrop ? .crop(source.image) : source.phoneCutout.map(StudioReference.piece) ?? .crop(source.image)
    }
}
