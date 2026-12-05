import FitEngine
import Foundation
import ImageIO
import Testing
import UIKit
@testable import FitMe

struct ImagePipelineTests {
    /// A red square filling the middle of a white photo.
    private func redSquarePhoto() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // pixels, not points: the default uses the screen scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format)
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1).setFill()
            context.fill(CGRect(x: 80, y: 40, width: 240, height: 220))
        }
    }

    private func pixelSize(of data: Data) throws -> (Int, Int) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    @Test func producesAllOutputsAndFindsTheRed() async throws {
        let result = try await ImagePipeline().process(redSquarePhoto())

        #expect(try pixelSize(of: result.photoJPEG) == (400, 300))
        #expect(try pixelSize(of: result.cutoutPNG) == (512, 512))
        #expect(try pixelSize(of: result.taggingJPEG) == (1024, 1024))
        let dominant = try #require(result.colors.first)
        #expect(dominant.lch.neutrality == .chromatic)
        #expect(OKLCH.hueDistance(dominant.lch.h, 29) < 15, "expected red, got \(dominant.hex)")
    }

    /// Red on the left, blue on the right, on white.
    private func redAndBluePhoto() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format)
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            UIColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1).setFill()
            context.fill(CGRect(x: 40, y: 40, width: 120, height: 120))
            UIColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: 240, y: 40, width: 120, height: 120))
        }
    }

    @Test func cropKeepsOnlyWhatIsInsideTheBox() async throws {
        let pipeline = ImagePipeline()
        let photo = try await pipeline.process(redAndBluePhoto())
        // The tagging square shows both squares (x 40...360 of the photo) across x 6%...94%; the red one is the left
        // part of that, x 6%...44%.
        let cropped = try await pipeline.crop(photo, to: ItemBox(x0: 60, y0: 280, x1: 470, y1: 720), turn: .upright)

        #expect(try pixelSize(of: cropped.cutoutPNG) == (512, 512))
        #expect(cropped.colors.allSatisfy { OKLCH.hueDistance($0.lch.h, 264) > 40 }, "blue should be cropped away")
        let dominant = try #require(cropped.colors.first)
        #expect(OKLCH.hueDistance(dominant.lch.h, 29) < 15, "expected red, got \(dominant.hex)")
    }

    @Test func theBoxMapsIntoThePhotoWithAMarginAndStaysInBounds() {
        let reading = PhotoReading(
            correction: .none,
            instances: .none(width: 1000, height: 1000),
            likelyPiece: [],
            taggingFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000)
        )
        let rect = reading.photoRect(for: ItemBox(x0: 0, y0: 500, x1: 500, y1: 1000), margin: 0.03)
        #expect(rect == CGRect(x: 0, y: 470, width: 530, height: 530))
    }

    /// A photo of `piece` turned `degrees` clockwise, `size` big, in the middle of a `background` photo.
    private func photo(
        of piece: UIColor,
        size: CGSize = CGSize(width: 240, height: 90),
        turnedBy degrees: Double = 0,
        on background: UIColor = .white
    ) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                background.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                context.cgContext.translateBy(x: 200, y: 200)
                context.cgContext.rotate(by: degrees * .pi / 180)
                piece.setFill()
                context.fill(CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            }
    }

    /// The alpha of an image, 0...1 per pixel, and its width.
    private func alpha(of data: Data) throws -> (values: [Float], width: Int) {
        let image = try ImagePipeline.decode(data)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &bytes,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (stride(from: 3, to: bytes.count, by: 4).map { Float(bytes[$0]) / 255 }, image.width)
    }

    /// A 240 by 90 bar shot 10° crooked comes out level: as long and as thin as it is.
    @Test func aCrookedPieceComesOutStraight() async throws {
        let result = try await ImagePipeline().process(photo(of: .systemRed, turnedBy: 10))

        let cutout = try alpha(of: result.cutoutPNG)
        #expect(result.hasCutout)
        #expect(SubjectTilt.degrees(of: cutout.values, width: cutout.width) == nil, "straightened")
        let middleRow = (0 ..< cutout.width).filter { cutout.values[256 * cutout.width + $0] > 0.5 }.count
        let middleColumn = (0 ..< cutout.width).filter { cutout.values[$0 * cutout.width + 256] > 0.5 }.count
        let ratio = Double(middleRow) / Double(middleColumn)
        #expect(abs(ratio - 240.0 / 90) < 0.2, "a crooked bar would come out fatter: \(ratio)")
    }

    /// Framing: whatever its size in the photo, a piece fills the cutout the same way.
    @Test func smallAndLargePiecesFillTheCutoutAlike() async throws {
        func filled(_ size: CGSize) async throws -> Int {
            let result = try await ImagePipeline().process(photo(of: .systemTeal, size: size))
            let cutout = try alpha(of: result.cutoutPNG)
            let columns = (0 ..< cutout.width).filter { x in cutout.values[256 * cutout.width + x] > 0.5 }
            return columns.count
        }
        let small = try await filled(CGSize(width: 120, height: 45))
        let large = try await filled(CGSize(width: 320, height: 120))
        #expect(abs(small - large) <= 4)
        #expect(abs(large - 451) <= 4, "the long side fills the square less the padding: \(large)")
    }

    /// The whole tagging square as the tagger's box: everything that was lifted.
    private let wholeBox = ItemBox(x0: 60, y0: 60, x1: 940, y1: 940)

    /// A diamond: a square turned 45°, which cuts out as a shape, not a rectangle filling its box.
    private func diamond(_ color: UIColor, on background: UIColor = .white) -> Data {
        photo(of: color, size: CGSize(width: 160, height: 160), turnedBy: 45, on: background)
    }

    @Test func theStudioSourceIsThePieceOnABackgroundItCanBeCutOutOf() async throws {
        let pipeline = ImagePipeline()
        let dark = try await pipeline.crop(pipeline.process(diamond(.systemIndigo)), to: wholeBox, turn: .upright)
        #expect(!dark.studioSourceIsCrop)
        let darkSource = try ImagePipeline.decode(#require(dark.studioSource))
        #expect(darkSource.width == 1024)
        #expect(try isClose(corner(of: darkSource), to: 255))

        let white = UIColor(red: 0.97, green: 0.97, blue: 0.96, alpha: 1)
        let light = try await pipeline.crop(
            pipeline.process(diamond(white, on: UIColor(white: 0.45, alpha: 1))),
            to: wholeBox,
            turn: .upright
        )
        let lightCorner = try corner(of: ImagePipeline.decode(#require(light.studioSource)))
        #expect(isClose(lightCorner, to: 128), "\(lightCorner), \(light.colors.map(\.hex))")
    }

    /// Codex review: without the tagger's box, what was lifted may be the person or the bed, so nothing is sent.
    @Test func withoutTheTaggersBoxThereIsNothingToRedrawFrom() async throws {
        let photo = try await ImagePipeline().process(diamond(.systemIndigo))
        #expect(photo.hasCutout)
        #expect(photo.studioSource == nil)
    }

    /// Two shoes of a pair, side by side on white.
    private func shoes() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                UIColor.brown.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 50, y: 150, width: 130, height: 90))
                context.cgContext.fillEllipse(in: CGRect(x: 220, y: 150, width: 130, height: 90))
            }
    }

    /// Codex review: Vision lifts each shoe of a pair on its own; the box covers both, and both are kept.
    @Test func aPairOfShoesKeepsBothShoes() async throws {
        let pipeline = ImagePipeline()

        let cropped = try await pipeline.crop(pipeline.process(shoes()), to: wholeBox, turn: .upright)

        let cutout = try alpha(of: cropped.cutoutPNG)
        let row = 256 * cutout.width
        #expect(cutout.values[row + 256] < 0.5, "the gap between the shoes is in the middle")
        #expect(cutout.values[row + 100] > 0.5, "the left shoe")
        #expect(cutout.values[row + 412] > 0.5, "the right shoe")
    }

    /// Codex review: with Claude off there's no box, and the pair still keeps both shoes.
    @Test func aPairOfShoesKeepsBothShoesWithoutABox() async throws {
        let photo = try await ImagePipeline().process(shoes())

        let cutout = try alpha(of: photo.cutoutPNG)
        let row = 256 * cutout.width
        #expect(cutout.values[row + 256] < 0.5, "the gap between the shoes is in the middle")
        #expect(cutout.values[row + 100] > 0.5, "the left shoe")
        #expect(cutout.values[row + 412] > 0.5, "the right shoe")
    }

    /// A cream jacket on a white bed, which Vision (here: the plain backdrop) lifts together with the bed: the lifted
    /// thing covers most of the jacket's box, not all (the jacket reaches past the bed's edge, as in Nadav's photo).
    /// The phone version is then the photo cropped to the box, not a bed-shaped cutout.
    @Test func whatFillsTheTaggersBoxIsCroppedNotCutOut() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bed = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                UIColor(red: 0.7, green: 0.78, blue: 0.92, alpha: 1).setFill()
                context.fill(CGRect(x: 30, y: 90, width: 340, height: 220))
                UIColor(red: 0.92, green: 0.88, blue: 0.78, alpha: 1).setFill()
                context.fill(CGRect(x: 140, y: 60, width: 120, height: 120))
            }
        let pipeline = ImagePipeline()
        let photo = try await pipeline.process(bed)
        let frame = try #require(photo.reading).taggingFrame
        let jacket = CGRect(x: 140, y: 60, width: 120, height: 120)
        let box = ItemBox(
            x0: Int((jacket.minX - frame.minX) / frame.width * 1000),
            y0: Int((jacket.minY - frame.minY) / frame.height * 1000),
            x1: Int((jacket.maxX - frame.minX) / frame.width * 1000),
            y1: Int((jacket.maxY - frame.minY) / frame.height * 1000)
        )

        let cropped = try await pipeline.crop(photo, to: box, turn: .upright)

        #expect(!cropped.hasCutout)
        let cutout = try alpha(of: cropped.cutoutPNG)
        #expect(cutout.values[256 * cutout.width + 256] > 0.9)
        #expect(cropped.studioSource != nil)
        #expect(cropped.studioSourceIsCrop)
    }

    /// Codex review: a pouch, a flat bag or a folded sweater fills its own box; its mask is accurate and is kept. Only
    /// a lifted thing that spills well past the box (the bed) gives way to the crop.
    @Test func aPieceThatFillsItsOwnBoxKeepsItsCutout() async throws {
        let pipeline = ImagePipeline()
        let pouch = try await pipeline.crop(
            pipeline.process(photo(of: .systemIndigo, size: CGSize(width: 200, height: 200))),
            to: ItemBox(x0: 80, y0: 80, x1: 920, y1: 920),
            turn: .upright
        )

        let reading = try #require(pouch.reading)
        let box = reading.photoRect(for: ItemBox(x0: 80, y0: 80, x1: 920, y1: 920), margin: 0.03)
        #expect(200 * 200 / (box.width * box.height) > 0.9, "the pouch fills its box")
        #expect(pouch.hasCutout)
        // A crop would show the white margin around the pouch at its edge; the cutout starts with the pouch itself.
        let edge = try pixel(at: CGPoint(x: 33, y: 256), in: ImagePipeline.decode(pouch.cutoutPNG))
        #expect(!edge.allSatisfy { $0 > 230 }, "white at the edge: \(edge)")
        #expect(!pouch.studioSourceIsCrop)
        #expect(pouch.studioSource != nil, "a piece filling a normal-size box is still redrawn")
    }

    /// Codex review: with nothing lifted (a busy background), a box spanning the whole frame crops nothing away, and
    /// the scene is never sent. A piece big in the frame (its box 0.7 of the photo, like the cream shearling's) still
    /// is.
    @Test func aCropThatKeepsMostOfThePhotoIsNeverSent() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let busy = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                for index in 0 ..< 10 {
                    UIColor(hue: Double(index) / 10, saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
                    context.fill(CGRect(x: index * 40, y: 0, width: 40, height: 400))
                }
                UIColor.systemIndigo.setFill()
                context.fill(CGRect(x: 150, y: 150, width: 100, height: 100))
            }
        let pipeline = ImagePipeline()
        let photo = try await pipeline.process(busy)
        #expect(try #require(photo.reading).instances.isEmpty)

        let reading = try #require(photo.reading)
        func share(of box: ItemBox) -> Double {
            let rect = reading.photoRect(for: box, margin: 0.03)
            return rect.width * rect.height / (400 * 400)
        }

        let wholeFrame = ItemBox(x0: 103, y0: 103, x1: 899, y1: 899)
        #expect(share(of: wholeFrame) >= 0.95)
        let everything = try await pipeline.crop(photo, to: wholeFrame, turn: .upright)
        #expect(everything.studioSource == nil)

        let bigPiece = ItemBox(x0: 162, y0: 162, x1: 839, y1: 839)
        #expect(abs(share(of: bigPiece) - 0.7) < 0.03)
        let piece = try await pipeline.crop(photo, to: bigPiece, turn: .upright)
        #expect(piece.studioSource != nil)
        #expect(piece.studioSourceIsCrop)
    }

    /// Tagging says which way is up: a piece shot upside down (its red collar at the bottom) comes out collar up, in
    /// the phone version and in what's sent to be redrawn.
    @Test func thePieceIsTurnedTheWayTaggingSaysIsUp() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let upsideDown = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                UIColor.systemIndigo.setFill()
                context.fill(CGRect(x: 140, y: 80, width: 120, height: 240))
                UIColor.systemRed.setFill()
                context.fill(CGRect(x: 140, y: 260, width: 120, height: 60))
            }
        let pipeline = ImagePipeline()

        let cropped = try await pipeline.crop(pipeline.process(upsideDown), to: wholeBox, turn: .halfTurn)

        let cutout = try ImagePipeline.decode(cropped.cutoutPNG)
        #expect(try isRed(pixel(at: CGPoint(x: 256, y: 70), in: cutout)), "the collar is at the top")
        #expect(try !isRed(pixel(at: CGPoint(x: 256, y: 420), in: cutout)))
        let source = try ImagePipeline.decode(#require(cropped.studioSource))
        let top = CGPoint(x: source.width / 2, y: source.height / 8)
        #expect(try isRed(pixel(at: top, in: source)), "the redraw starts collar up too")
    }

    private func isRed(_ pixel: [UInt8]) -> Bool {
        pixel[0] > 180 && pixel[1] < 110 && pixel[2] < 110
    }

    /// One pixel's red, green and blue, from the top left.
    private func pixel(at point: CGPoint, in image: CGImage) throws -> [UInt8] {
        let one = try #require(image.cropping(to: CGRect(x: point.x, y: point.y, width: 1, height: 1)))
        return try corner(of: one)
    }

    /// JPEG may move a plain color by a step or two.
    private func isClose(_ pixel: [UInt8], to value: Int) -> Bool {
        pixel.allSatisfy { abs(Int($0) - value) <= 3 }
    }

    /// The top-left pixel's red, green and blue.
    private func corner(of photo: CGImage) throws -> [UInt8] {
        let image = try #require(photo.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(bytes.prefix(3))
    }

    @Test func rejectsDataThatIsNotAnImage() async {
        await #expect(throws: ImagePipelineError.self) { try await ImagePipeline().process(Data("nope".utf8)) }
    }
}

// MARK: - Reading a studio photo back

extension ImagePipelineTests {
    /// Whether a drawing is the same piece is the judge's call (`StudioDrawing.accepted`), before this: a drawing in
    /// another color is cut out too, and its added color is only measured, for the log.
    @Test func aStudioPhotoIsCutOutAndAnAddedColorIsOnlyMeasured() async throws {
        let pipeline = ImagePipeline()
        let phone = try await pipeline.crop(pipeline.process(diamond(.systemRed)), to: wholeBox, turn: .upright)
        let reference = StudioReference.piece(phone.cutoutPNG)
        let red = photo(of: .systemRed, size: CGSize(width: 260, height: 260))

        let same = try await pipeline.studioCutout(from: red, against: reference, background: .white)
        #expect(try pixelSize(of: same) == (512, 512))
        #expect(ImagePipeline.readStudio(red, against: reference, background: .white).measured.addsColor == false)

        let other = ImagePipeline.readStudio(photo(of: .systemBlue), against: reference, background: .white)
        #expect(other.measured.addsColor == true)
        #expect(try pixelSize(of: other.cutout.get()) == (512, 512))
    }

    /// Codex review: a cream piece cropped from a light sheet. Its redraw is cut out whole; the crop is an opaque
    /// photo,
    /// so its colors, sheet included, are only what the redraw's colors are compared with.
    @Test func aRedrawOfACropIsOnlyCheckedForAddedColors() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func cream(on background: UIColor) -> Data {
            UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format)
                .jpegData(withCompressionQuality: 0.95) { context in
                    background.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
                    UIColor(red: 0.925, green: 0.91, blue: 0.87, alpha: 1).setFill()
                    context.fill(CGRect(x: 80, y: 60, width: 240, height: 280))
                    UIColor(white: 0.15, alpha: 1).setFill()
                    context.fill(CGRect(x: 196, y: 60, width: 8, height: 280))
                }
        }
        let crop = cream(on: UIColor(red: 0.965, green: 0.965, blue: 0.955, alpha: 1))
        let redrawn = cream(on: .white)

        let cutout = try await ImagePipeline().studioCutout(from: redrawn, against: .crop(crop), background: .white)

        #expect(try pixelSize(of: cutout) == (512, 512))
    }

    /// Codex review: a worn photo, where Vision lifts the whole person and the tagger's box spans nearly the whole
    /// frame. The person covers little of the box, but the cutout would carry the face: no source.
    @Test func aPersonInANearWholeFrameBoxIsNeverSent() async throws {
        let person = photo(of: .systemIndigo, size: CGSize(width: 150, height: 380))
        let pipeline = ImagePipeline()
        let photo = try await pipeline.process(person)
        let reading = try #require(photo.reading)
        let rect = reading.photoRect(for: wholeBox, margin: 0.03)
        #expect(rect.width * rect.height / (400 * 400) > 0.85, "the box is nearly the whole frame")

        let cropped = try await pipeline.crop(photo, to: wholeBox, turn: .upright)

        #expect(cropped.hasCutout)
        #expect(cropped.studioSource == nil)
    }

    /// Codex review: a lifted surface (here a big sheet on a white floor) exactly filling a box over nearly the whole
    /// frame neither spills past the box nor is a crop, but its cutout is the scene: no source.
    @Test func aCutoutFillingANearWholeFrameBoxIsNeverSent() async throws {
        let sheet = photo(
            of: UIColor(red: 0.7, green: 0.78, blue: 0.92, alpha: 1),
            size: CGSize(width: 370, height: 370)
        )
        let pipeline = ImagePipeline()
        let photo = try await pipeline.process(sheet)
        let reading = try #require(photo.reading)
        let rect = reading.photoRect(for: wholeBox, margin: 0.03)
        #expect(rect.width * rect.height / (400 * 400) > 0.85, "the box is nearly the whole frame")

        let cropped = try await pipeline.crop(photo, to: wholeBox, turn: .upright)

        #expect(cropped.hasCutout)
        #expect(cropped.studioSource == nil)
    }
}
