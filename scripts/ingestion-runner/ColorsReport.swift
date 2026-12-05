import FitEngine
import Foundation

/// `colors.md`: the colors the app stores for each photo (the phone's) beside the same measurement on the studio
/// photo, as the engine reads them. A measurement only: the app stores the phone's.
enum ColorsReport {
    static let file = "colors.md"

    static func write(_ records: [PhotoRecord], to out: URL) throws {
        var lines = [
            "# Stored colors: phone against studio",
            "",
            "Each palette is `ColorExtractor.dominantColors` on the piece's opaque pixels: the phone's after the " +
                "crop (what the app stores), and the accepted studio photo's (\"earlier run:\" when a replay kept an " +
                "earlier run's studio photo and made none). Hex, share and primary `ColorFamily`; " +
                "\"significant\" is what `Item.significantColors` keeps (the primary, and any of a quarter or more).",
            "",
            "| Photo | Phone colors | Phone significant | Studio colors | Studio significant | Same primary family |",
            "|---|---|---|---|---|---|",
        ]
        for record in records {
            let phone = record.colors.map(\.item)
            // A replay that made no studio photo shows the earlier run's, named so, when it kept that photo: the
            // contact sheet's choice.
            let isEarlierShown = PhotoRun.studioPhoto(in: out.appending(path: record.photo))?.isEarlier == true
            let earlier = record.studioColors == nil && isEarlierShown ? record.earlierStudio?.studioColors : nil
            let studio = (record.studioColors ?? earlier)?.map(\.item)
            let label = earlier == nil ? "" : "earlier run: "
            let same: String = switch (phone.first, studio?.first) {
            case let (phone?, studio?): label + (phone.family == studio.family ? "yes" : "no")
            default: "no studio palette"
            }
            let studioCells = studio.map { "\(label)\(palette($0)) | \(label)\(significant($0, record))" }
            lines.append(
                "| \(record.photo) | \(palette(phone)) | \(significant(phone, record)) | " +
                    "\(studioCells ?? "none | none") | \(same) |"
            )
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: out.appending(path: file), options: .atomic)
    }

    private static func palette(_ colors: [ItemColor]) -> String {
        colors.map { "\($0.hex) \(Int(($0.proportion * 100).rounded()))% \($0.family.rawValue)" }
            .joined(separator: ", ")
    }

    /// The colors as `FitEngine.Item` keeps them, for the piece as tagged.
    private static func significant(_ colors: [ItemColor], _ record: PhotoRecord) -> String {
        let tags = record.tagging?.tags ?? .blank
        return tags.item(id: record.photo, colors: colors).significantColors.map(\.family.rawValue)
            .joined(separator: ", ")
    }
}

private extension PhotoRecord.Color {
    var item: ItemColor {
        ItemColor(hex: hex, proportion: share)
    }
}
