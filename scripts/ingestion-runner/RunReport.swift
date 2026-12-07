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
            "| Photo | Outcome | Why | Verdict | Source | Background | Main colors |",
            "|---|---|---|---|---|---|---|",
        ]
        for record in records {
            let main = record.colors.prefix(3).map { "\($0.hex) \(percent($0.share))" }.joined(separator: ", ")
            lines.append(
                "| \(record.photo) | \(record.outcome?.rawValue ?? "") | \(record.why) | " +
                    "\(record.verdict?.verdict ?? "") | \(record.studioSource ?? "") | " +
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
    Correction: the gains on linear red, green and blue, and the exposure in them. The reference is the whitest part \
    of the background (OKLab lightness and chroma): trusted with the full white balance, narrowed, or not neutral \
    (mild).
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
        add("Correction", record.correction.map(correction))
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
            add("Phone palette\(record.reference == "crop" ? " (crop)" : "")", palette(palettes.phone))
            add("Studio palette", colors(palettes.studio))
        }
        add("Adds a color (logged only)", record.addsColor.map { $0 ? "yes" : "no" })
        add("Verdict", record.verdict.map(judgment))
        add("Earlier verdict (history only)", record.verdictHistory.map(judgment))
        add("Pair check failed", record.failedPairing)
        add("Request fields sent", record.requestFields.map { fields in
            fields.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        })
        add("Earlier run's studio result", record.earlierStudio.map(earlier))
        let durations = record.durations
        let timed = [
            ("process", durations.process), ("read", durations.read), ("render", durations.render),
            ("draw", durations.draw), ("judge", durations.judge), ("studioCutout", durations.studioCutout),
        ].compactMap { name, seconds in seconds.map { "\(name) \(String(format: "%.1f", $0)) s" } }
        add("Durations", timed.isEmpty ? nil : timed.joined(separator: ", "))
        lines.append("")
        return lines
    }

    private static func correction(_ correction: PhotoRecord.Correction) -> String {
        var text = "R \(number(correction.red)) G \(number(correction.green)) B \(number(correction.blue)), " +
            "exposure \(number(correction.exposure))"
        if let wanted = correction.exposureWanted {
            text += " (wanted \(number(wanted)))"
        }
        if let lightness = correction.referenceLightness, let chroma = correction.referenceChroma {
            let use = correction.isNeutral == true ? (correction.isTrusted == true ? "trusted" : "narrowed") : "mild"
            text += "; reference L \(number(lightness)) C \(String(format: "%.3f", chroma)), \(use)"
        }
        if let clipping = correction.clipping {
            text += "; clipping R/G/B " + clipping.map(percent).joined(separator: "/")
        }
        return text
    }

    private static func judgment(_ judgment: PhotoRecord.Judgment) -> String {
        let problems = judgment.problems.isEmpty ? "" : ": \(judgment.problems.joined(separator: ", "))"
        return judgment.verdict + problems + (judgment.tokens.map { " (\($0) tokens)" } ?? "")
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
        if let verdict = studio.verdict {
            parts.append("verdict \(judgment(verdict))")
        }
        if let palettes = studio.palettes {
            parts.append("phone palette \(palette(palettes.phone)); studio palette \(colors(palettes.studio))")
        }
        return parts.joined(separator: "; ")
    }

    private static func colors(_ colors: [PhotoRecord.Color]) -> String {
        colors.map { "\($0.hex) \(percent($0.share))" }.joined(separator: ", ")
    }

    private static func palette(_ colors: [PhotoRecord.Color]?) -> String {
        colors.map(Self.colors) ?? "unreadable"
    }

    private static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}
