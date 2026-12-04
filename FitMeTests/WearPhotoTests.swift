import FitEngine
import Foundation
import SwiftData
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import FitMe

/// A photo of you in an outfit you wore: kept with the wear, and shown when the outfit comes up again.
@MainActor
struct WearPhotoTests {
    let container = try! Persistence.makeInMemoryContainer()
    let calendar = TripFixtures.calendar
    let photo = Data("a photo".utf8)

    private func outfit(_ ids: [String]) throws -> Outfit {
        let items = try DemoCloset.items()
        return Outfit(items: ids.compactMap { id in items.first { $0.id == id } })
    }

    private func wears() throws -> [WearEntry] {
        try container.mainContext.fetch(FetchDescriptor<WearEntry>())
    }

    /// Kept, replaced and removed in a store on disk that is closed and opened again each time: the photo lives
    /// outside the database file, and what counts is what's there at the next launch.
    @Test func aPhotoIsKeptReplacedAndRemovedAcrossLaunches() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let open = {
            try ModelContainer(
                for: Schema(Persistence.models),
                configurations: ModelConfiguration(url: folder.appending(path: "FitMe.store"))
            )
        }
        let onlyWear = { (store: ModelContainer) in
            try #require(try store.mainContext.fetch(FetchDescriptor<WearEntry>()).first)
        }
        let first = Date(timeIntervalSinceReferenceDate: 1000), second = Date(timeIntervalSinceReferenceDate: 2000)

        var store = try open()
        var recorder = FeedbackRecorder(context: store.mainContext)
        try recorder.setPhoto(photo, for: recorder.wear(outfit(["t07", "b04", "s03"]), occasion: .casual), at: first)

        store = try open()
        #expect(try onlyWear(store).photo == photo)
        #expect(try onlyWear(store).photoAddedAt == first)
        #expect(try onlyWear(store).hasPhoto)

        // A replacement is told from the photo it replaced, even one of the same size.
        let newer = Data("b photo".utf8)
        recorder = FeedbackRecorder(context: store.mainContext)
        try recorder.setPhoto(newer, for: onlyWear(store), at: second)
        store = try open()
        #expect(try onlyWear(store).photo == newer)
        #expect(try onlyWear(store).photoAddedAt == second)

        recorder = FeedbackRecorder(context: store.mainContext)
        try recorder.setPhoto(nil, for: onlyWear(store))
        store = try open()
        #expect(try onlyWear(store).photo == nil)
        #expect(try !onlyWear(store).hasPhoto)
    }

    /// "Undo" on the toast that logged a wear takes it back, but not once a photo was kept with it: the photo would
    /// go without the question its card asks.
    @Test func undoLeavesAWearThatHasAPhoto() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let plain = try recorder.wear(outfit(["t07", "b04", "s03"]), occasion: .casual)
        let photographed = try recorder.wear(outfit(["t01", "b04", "s03"]), occasion: .casual)
        try recorder.setPhoto(photo, for: photographed)

        recorder.undoWear(plain)
        recorder.undoWear(photographed)

        #expect(try wears().map(\.photo) == [photo])
    }

    @Test func takingAWearBackTakesItsPhotoWithIt() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let entry = try recorder.wear(outfit(["t07", "b04", "s03"]), occasion: .casual)
        try recorder.setPhoto(photo, for: entry)

        recorder.unwear(entry)

        #expect(try wears().isEmpty)
    }

    /// Suggested again, an outfit shows the latest photo kept of it: not an older one, not a later wear without a
    /// photo, and not another outfit's.
    @Test func anOutfitShowsTheLatestPhotoKeptOfIt() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let worn = try outfit(["t07", "b04", "s03"])
        let first = recorder.wear(worn, occasion: .casual, on: TripFixtures.day(-20))
        let second = recorder.wear(worn, occasion: .casual, on: TripFixtures.day(-10))
        recorder.wear(worn, occasion: .casual, on: TripFixtures.day(-2))
        let other = try recorder.wear(outfit(["t01", "b04", "s03"]), occasion: .casual, on: TripFixtures.day(-1))
        try recorder.setPhoto(Data("first".utf8), for: first)
        try recorder.setPhoto(Data("second".utf8), for: second)
        try recorder.setPhoto(Data("other".utf8), for: other)

        let shown = try WearEntry.latestWithPhoto(of: worn.id, in: wears())

        #expect(shown?.photo == Data("second".utf8))
        #expect(try WearEntry.latestWithPhoto(of: outfit(["t02", "b04", "s03"]).id, in: wears()) == nil)
    }

    /// The same outfit with another bag is the same outfit, so the photo shows for it too.
    @Test func thePhotoShowsWhateverExtrasGoWithTheOutfit() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let items = try DemoCloset.items()
        let bag = try #require(items.first { $0.category == .bag })
        let plain = try outfit(["t07", "b04", "s03"])
        let withBag = Outfit(items: plain.allItems + [bag])
        try recorder.setPhoto(photo, for: recorder.wear(plain, occasion: .casual))

        #expect(try WearEntry.latestWithPhoto(of: withBag.id, in: wears())?.photo == photo)
    }

    @Test func thePhotoSaysWhenItWasTaken() throws {
        let recorder = FeedbackRecorder(context: container.mainContext)
        let worn = try outfit(["t07", "b04", "s03"])
        let caption = { (daysAgo: Int) in
            recorder.wear(worn, occasion: nil, on: TripFixtures.day(-daysAgo).addingTimeInterval(9 * 3600))
                .photoCaption(now: TripFixtures.now, calendar: calendar)
        }

        #expect(caption(0) == "You, today")
        #expect(caption(1) == "You, yesterday")
        #expect(caption(5) == "You, Nov 1")
        #expect(caption(400) == "You, Oct 2, 2025")
    }

    /// A wide picture, red on its left half and blue on its right, 3200 by 2400 pixels.
    private func sidewaysPicture() throws -> CGImage {
        let size = CGSize(width: 3200, height: 2400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1600, height: 2400))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 1600, y: 0, width: 1600, height: 2400))
        }
        return try #require(picture.cgImage)
    }

    /// Whether the pixel at this point is more red than blue.
    private func isRed(_ image: UIImage, at point: CGPoint) throws -> Bool {
        let pixel = try #require(image.cgImage?.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))))
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return rgba[0] > rgba[2]
    }

    /// What's kept of a photo held sideways: upright (the camera's "turn it right" tag applied, so the red half is on
    /// top), 1600 pixels on its long edge, and a JPEG.
    private func expectUprightAndSmaller(_ kept: Data) throws {
        let image = try #require(UIImage(data: kept))
        #expect(image.imageOrientation == .up)
        #expect(image.size == CGSize(width: 1200, height: 1600))
        #expect(kept.starts(with: [0xFF, 0xD8]), "a JPEG")
        #expect(try isRed(image, at: CGPoint(x: 600, y: 200)))
        #expect(try !isRed(image, at: CGPoint(x: 600, y: 1400)))
    }

    /// A library photo is a file: its pixels lie sideways with a tag saying which way is up.
    @Test func aLibraryPhotoIsKeptUprightAndSmaller() async throws {
        let file = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let turnedRight = [kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue] as CFDictionary
        try CGImageDestinationAddImage(destination, sidewaysPicture(), turnedRight)
        #expect(CGImageDestinationFinalize(destination))

        let kept = try await WearPhoto.prepared(file as Data)

        try expectUprightAndSmaller(kept)
        #expect(kept.count < file.length)
    }

    /// The camera hands over an image, sideways pixels and an orientation, with no file in between.
    @Test func aCameraPhotoIsKeptUprightAndSmaller() async throws {
        let shot = try UIImage(cgImage: sidewaysPicture(), scale: 1, orientation: .right)

        try await expectUprightAndSmaller(WearPhoto.prepared(shot))
    }

    @Test func somethingThatIsNotAPhotoIsRefused() async {
        await #expect(throws: ImagePipelineError.unreadableImage) {
            try await WearPhoto.prepared(Data("not an image".utf8))
        }
    }
}
