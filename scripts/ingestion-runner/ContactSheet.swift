import CoreGraphics
import CoreText
import Foundation

/// `sheet.jpg`: a row per photo, with the original, the phone version, the raw drawing and the studio result side by
/// side, and what came of it.
enum ContactSheet {
    static let file = "sheet.jpg"
    private static let cell = 320
    private static let label = 28
    private static let gap = 8
    private static let columns = ["original", "phone version", "drawing", "studio result"]

    static func write(_ records: [PhotoRecord], from out: URL) throws {
        let width = columns.count * (cell + gap) + gap
        let row = label + cell + gap
        let height = records.count * row + label + gap
        guard let context = ImagePipeline.rgbaContext(width: width, height: height) else {
            throw ImagePipelineError.encodingFailed
        }
        fill(context, CGRect(x: 0, y: 0, width: width, height: height), gray: 1)
        for (index, name) in columns.enumerated() {
            text(name, in: context, x: gap + index * (cell + gap), y: height - label + 8)
        }
        for (index, record) in records.enumerated() {
            let top = height - label - index * row
            let folder = out.appending(path: record.photo)
            // A replay that ran only the phone stage shows the earlier run's drawing and studio photo, marked so.
            let studioFolder = record
                .outcome == .notChecked || (record.earlierStudio != nil && drawing(in: folder) == nil)
                ? folder.appending(path: PhotoRun.File.earlierStudio)
                : folder
            let why = record.fidelity.flatMap { $0 == "accepted" ? nil : $0 } ?? record.detail
            let earlier = record.earlierStudio
                .map { "; drawing and studio from the earlier run: \($0.outcome?.rawValue ?? "none")" }
            let caption = "\(record.photo): \(record.outcome?.rawValue ?? "?")" + (why.map { ", \($0)" } ?? "") +
                (earlier ?? "")
            text(caption, in: context, x: gap, y: top - label + 8)
            let images = [
                try? ImagePipeline.orientedImage(
                    from: Data(contentsOf: URL(fileURLWithPath: record.source)),
                    maxPixels: cell
                ),
                image(at: folder.appending(path: PhotoRun.File.phone)),
                drawing(in: studioFolder),
                image(at: studioFolder.appending(path: PhotoRun.File.studio)),
            ]
            for (column, image) in images.enumerated() {
                let frame = CGRect(x: gap + column * (cell + gap), y: top - label - cell, width: cell, height: cell)
                fill(context, frame, gray: 0.88)
                if let image {
                    context.draw(image, in: fitted(image, in: frame))
                }
            }
        }
        guard let sheet = context.makeImage() else { throw ImagePipelineError.encodingFailed }
        try ImagePipeline.encode(sheet, as: .jpeg).write(to: out.appending(path: file), options: .atomic)
    }

    private static func image(at url: URL) -> CGImage? {
        try? ImagePipeline.decode(Data(contentsOf: url))
    }

    private static func drawing(in folder: URL) -> CGImage? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.lastPathComponent.hasPrefix(PhotoRun.File.drawingName + ".") }.flatMap(image(at:))
    }

    private static func fitted(_ image: CGImage, in frame: CGRect) -> CGRect {
        let scale = min(frame.width / Double(image.width), frame.height / Double(image.height))
        let (width, height) = (Double(image.width) * scale, Double(image.height) * scale)
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    private static func fill(_ context: CGContext, _ rect: CGRect, gray: Double) {
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(rect)
    }

    private static func text(_ string: String, in context: CGContext, x: Int, y: Int) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 15, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
    }
}
