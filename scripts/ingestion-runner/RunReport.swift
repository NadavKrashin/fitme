import Foundation

/// `report.json` (every record, for a replay) and `report.md` (the same, to read).
enum RunReport {
    static let json = "report.json"
    static let markdown = "report.md"

    static func write(_ records: [PhotoRecord], heading: String, to out: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Atomic (a temporary file, then a rename): a run stopped mid-write leaves the last whole report for a replay.
        try encoder.encode(records).write(to: out.appending(path: json), options: .atomic)
        try Data(markdown(records, heading: heading).utf8).write(to: out.appending(path: markdown), options: .atomic)
    }

    static func read(from out: URL) throws -> [PhotoRecord] {
        try JSONDecoder().decode([PhotoRecord].self, from: Data(contentsOf: out.appending(path: json)))
    }

    private static func markdown(_ records: [PhotoRecord], heading: String) -> String {
        var lines = [
            "# Ingestion run",
            "",
            heading,
            "",
            "| Photo | Outcome | Why | Source | Background | Main colors |",
            "|---|---|---|---|---|---|",
        ]
        for record in records {
            let why = record.fidelity.flatMap { $0 == "accepted" ? nil : $0 } ?? record.detail ?? ""
            let main = record.colors.prefix(3).map { "\($0.hex) \(percent($0.share))" }.joined(separator: ", ")
            lines.append(
                "| \(record.photo) | \(record.outcome?.rawValue ?? "") | \(why) | \(record.studioSource ?? "") | " +
                    "\(record.background ?? "") | \(main) |"
            )
        }
        lines += ["", Self.exposureNote, ""]
        for record in records {
            lines += section(record)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static let exposureNote = """
    Exposure is derived from the gains (1 / (0.2126/R + 0.7152/G + 0.0722/B)): exact when the correction read a \
    white reference and no channel hit its balance limit (0.6 to 1.7); otherwise an indication only.
    """

    private static func section(_ record: PhotoRecord) -> [String] {
        var lines = ["## \(record.photo)", ""]
        func add(_ label: String, _ value: String?) {
            if let value {
                lines.append("- \(label): \(value)")
            }
        }
        add("Outcome", record.outcome.map { $0.rawValue + (record.detail.map { " (\($0))" } ?? "") })
        if let tagging = record.tagging {
            let tags = tagging.tags
            add("Tags", "\(tags.name), \(tags.category.rawValue), \(tags.subcategory), \(tags.pattern.rawValue)")
            add("Box", tagging.itemBox.map { "\($0.x0),\($0.y0) to \($0.x1),\($0.y1)" } ?? "none (unusable)")
            add("Turn", "\(tagging.turn.rawValue)")
            add("Neckline", tagging.neckline.rawValue)
        }
        add("Correction", record.correction.map {
            "R \(number($0.red)) G \(number($0.green)) B \(number($0.blue)), exposure \(number($0.exposure))"
        })
        add("Vision instances", record.instances.map(String.init))
        add("Phone version", record.phoneIsCutOut.map { $0 ? "cutout" : "photo or crop (no cutout)" })
        if let coverage = record.boxCoverage, let spill = record.boxSpill {
            add("Lifted in the box", "coverage \(number(coverage)), spill \(number(spill))")
        }
        add("Studio source", record.studioSource.map { "\($0), checked against \(record.reference ?? "?")" })
        add("Colors", record.colors.isEmpty ? nil : colors(record.colors))
        add("Background asked", record.background)
        add("Background chosen now", record.backgroundNowChosen)
        add("Drawn border", record.border.map {
            "median \($0.median.map(String.init).joined(separator: ",")), \(percent($0.agreement)) plain, " +
                ($0.isAsAsked ? "as asked" : "not as asked")
        })
        if let palettes = record.palettes {
            add("Phone palette\(palettes.phoneIsCutOut ? "" : " (crop)")", colors(palettes.phone))
            add("Studio palette", colors(palettes.studio))
        }
        add("Fidelity", record.fidelity)
        add("Earlier run's studio result", record.earlierStudio.map(earlier))
        let durations = record.durations
        let timed = [
            ("process", durations.process), ("read", durations.read), ("render", durations.render),
            ("studioCutout", durations.studioCutout),
        ].compactMap { name, seconds in seconds.map { "\(name) \(String(format: "%.1f", $0)) s" } }
        add("Durations", timed.isEmpty ? nil : timed.joined(separator: ", "))
        lines.append("")
        return lines
    }

    /// The earlier run's studio result, on one line, from a replay that ran the phone stage again.
    private static func earlier(_ studio: PhotoRecord.EarlierStudio) -> String {
        var parts = [studio.outcome?.rawValue ?? "none"]
        parts += [
            studio.fidelity.flatMap { $0 == "accepted" ? nil : $0 },
            studio.detail,
            studio.background.map { "asked \($0)" },
        ].compactMap(\.self)
        if let border = studio.border {
            parts.append("border \(border.median.map(String.init).joined(separator: ",")) \(percent(border.agreement))")
        }
        if let palettes = studio.palettes {
            parts.append("phone palette \(colors(palettes.phone)); studio palette \(colors(palettes.studio))")
        }
        return parts.joined(separator: "; ")
    }

    private static func colors(_ colors: [PhotoRecord.Color]) -> String {
        colors.map { "\($0.hex) \(percent($0.share))" }.joined(separator: ", ")
    }

    private static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}
