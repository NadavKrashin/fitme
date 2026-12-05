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
            // Each of the drawing and the studio photo comes from this run's folder when it made one, or from the
            // earlier run's, kept by a phone replay; the caption names those that came from the earlier run.
            let kept = folder.appending(path: PhotoRun.File.earlierStudio)
            let drawingFile = PhotoRun.drawing(in: folder) ?? PhotoRun.drawing(in: kept)
            let studioFile = [folder, kept].map { $0.appending(path: PhotoRun.File.studio) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            let fromEarlier = [("drawing", drawingFile), ("studio photo", studioFile)]
                .compactMap { name, file in
                    file?.deletingLastPathComponent().lastPathComponent == PhotoRun.File.earlierStudio ? name : nil
                }
            let why = record.why.isEmpty ? "" : ", \(record.why)"
            let earlier = fromEarlier.isEmpty ? "" : "; \(fromEarlier.joined(separator: " and ")) from the earlier run"
            let caption = "\(record.photo): \(record.outcome?.rawValue ?? "?")\(why)\(earlier)"
            text(caption, in: context, x: gap, y: top - label + 8)
            let images = [
                try? ImagePipeline.orientedImage(
                    from: Data(contentsOf: URL(fileURLWithPath: record.source)),
                    maxPixels: cell
                ),
                image(at: folder.appending(path: PhotoRun.File.phone)),
                drawingFile.flatMap(image(at:)),
                studioFile.flatMap(image(at:)),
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
