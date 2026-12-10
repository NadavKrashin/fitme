import FitEngine
import Foundation
import os
import SwiftData
import Testing
import UIKit
@testable import FitMe

/// A piece shot close up, its box over nearly the whole photo: nothing is sent on its own, and the owner is told why.
/// A whole piece Vision cut out is kept, sent only when the owner taps Make a studio photo, having seen it.
@MainActor
struct StudioCloseUpTests {
    let container = try! Persistence.makeInMemoryContainer()

    private func model(
        studio: FakeStudio,
        processor: FakePhotoProcessor,
        consent: ConsentBox = ConsentBox(.allowed, studio: .allowed)
    ) -> CaptureModel {
        CaptureModel(
            processor: processor,
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: consent,
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: "product-image"),
            context: container.mainContext
        )
    }

    private func draft() throws -> CaptureDraft {
        try #require(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first)
    }

    private static let retake = "Too close for a studio photo. "
        + "Retake it with the whole piece and a little space around it."
    private static let notSentAlone = "Shot close up, so it wasn't sent for a studio photo on its own."

    // MARK: Sending

    @Test func aCloseUpIsntSentOnItsOwn() async throws {
        let studio = FakeStudio()
        await model(studio: studio, processor: FakePhotoProcessor(hasStudioSource: true, isTooClose: true))
            .importPhotos(loaders([Data([1])]))

        let draft = try draft()
        #expect(draft.studioState == .tooClose)
        #expect(draft.studioSource != nil, "kept for the owner to send")
        #expect(studio.requests.isEmpty)
    }

    @Test func aCloseUpIsSentWhenTheOwnerAsks() async throws {
        let studio = FakeStudio()
        let capture = model(studio: studio, processor: FakePhotoProcessor(hasStudioSource: true, isTooClose: true))
        await capture.importPhotos(loaders([Data([1])]))

        try await capture.makeStudioPhoto(for: draft())

        #expect(studio.requests.count == 1)
        #expect(try draft().studioState == .done)
    }

    @Test func aCloseUpWithNothingKeptSendsNothing() async throws {
        let studio = FakeStudio()
        let capture = model(studio: studio, processor: FakePhotoProcessor(hasStudioSource: false, isTooClose: true))
        await capture.importPhotos(loaders([Data([1])]))

        try await capture.makeStudioPhoto(for: draft())

        #expect(try draft().studioState == .tooClose)
        #expect(studio.requests.isEmpty)
    }

    /// The photos held back while the studio question was open are sent once it's answered: never a close-up.
    @Test func aCloseUpIsntSentWhenTheStudioQuestionIsAnswered() async throws {
        let studio = FakeStudio()
        let consent = ConsentBox(.allowed, studio: .notAsked)
        let capture = model(
            studio: studio,
            processor: FakePhotoProcessor(hasStudioSource: true, isTooClose: true),
            consent: consent
        )
        await capture.importPhotos(loaders([Data([1])]))
        consent.writeStudio(.allowed)

        await capture.makeWaitingStudioPhotos()

        #expect(studio.requests.isEmpty)
        #expect(try draft().studioState == .tooClose)
    }

    // MARK: What's said and offered

    @Test func aCloseUpSaysWhyAndOffersToSendWhatWasKept() {
        let kept = CaptureDraft(originalImage: Data([1]))
        kept.startStudio(phoneCutout: Data([2]), source: Data([3]), isTooClose: true)
        #expect(kept.studioNote(canMake: true) == Self.notSentAlone, "above the Make a studio photo button")
        #expect(kept.offersStudioPhoto(canMake: true))
        #expect(!kept.offersStudioPhoto(canMake: false), "a build that can't draw")
        #expect(kept.studioNote(canMake: false) == Self.retake, "no button: the reason is given anyway")

        let nothingKept = CaptureDraft(originalImage: Data([1]))
        nothingKept.startStudio(phoneCutout: Data([2]), source: nil, isTooClose: true)
        #expect(nothingKept.studioState == .tooClose)
        #expect(nothingKept.studioNote(canMake: true) == Self.retake)
        #expect(!nothingKept.offersStudioPhoto(canMake: true))
    }

    @Test func otherPiecesSayWhatTheySaidBefore() {
        let untried = CaptureDraft(originalImage: Data([1]))
        untried.startStudio(phoneCutout: Data([2]), source: Data([3]))
        #expect(untried.studioNote(canMake: true) == nil)
        #expect(untried.offersStudioPhoto(canMake: true))

        untried.studioState = .failed
        #expect(untried.studioNote(canMake: true) == "Couldn't make a studio photo. Your photo is kept.")

        let notFound = CaptureDraft(originalImage: Data([1]))
        notFound.startStudio(phoneCutout: Data([2]), source: nil)
        #expect(notFound.studioState == .notEligible)
        #expect(notFound.studioNote(canMake: true) == nil)
        #expect(!notFound.offersStudioPhoto(canMake: true))
    }

    // MARK: The pipeline

    private static let side = 400

    /// A 400 by 400 photo of indigo `piece` (and `tip`) on white, on a gray `mat` when given, read as Vision would:
    /// one instance per rectangle in `found`, or the piece with its tip. With `mended`, Vision's masks are repaired as
    /// the app repairs them.
    private func visionPhoto(
        piece: CGRect,
        tip: CGRect? = nil,
        mat: CGRect? = nil,
        found: [CGRect]? = nil,
        mended: Bool = false
    ) throws -> ProcessedPhoto {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: Self.side, height: Self.side), format: format)
            .jpegData(withCompressionQuality: 0.95) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
                if let mat {
                    UIColor(white: 0.5, alpha: 1).setFill()
                    context.fill(mat)
                }
                UIColor.systemIndigo.setFill()
                context.fill(piece)
                tip.map(context.fill)
            }
        // One mask per thing found; by default the piece, with its tip.
        let masks = (found ?? [piece]).map { thing in
            (0 ..< Self.side * Self.side).map { index -> UInt8 in
                let point = CGPoint(x: index % Self.side, y: index / Self.side)
                return thing.contains(point) || (found == nil && tip?.contains(point) == true) ? 255 : 0
            }
        }
        let instances = if mended {
            try ImagePipeline.instances(
                vision: masks,
                bitmap: #require(SubjectMask.Bitmap(ImagePipeline.decode(jpeg))),
                fallback: .photo
            )
        } else {
            SubjectInstances(width: Self.side, height: Self.side, masks: masks, isFromVision: true)
        }
        let reading = PhotoReading(
            correction: .none,
            instances: instances,
            likelyPiece: [0],
            taggingFrame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        )
        return ProcessedPhoto(
            photoJPEG: jpeg,
            cutoutPNG: Data(),
            taggingJPEG: Data(),
            colors: [],
            hasCutout: true,
            reading: reading
        )
    }

    /// Nobody in the photo, as the detectors would say of a flat lay; a test asking about people passes its own answer.
    private func pipeline(_ people: PeopleInPhoto = .nobody) -> ImagePipeline {
        ImagePipeline(findPeople: { _ in people })
    }

    /// The tagging square is the photo here: thousandths of it, with the margin, cover 0.96 of the photo.
    private let nearlyWhole = ItemBox(x0: 40, y0: 40, x1: 960, y1: 960)

    @Test func aWholePieceVisionCutOutCloseUpIsKeptToSendByHand() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 30, y: 30, width: 340, height: 340))

        let cropped = try await pipeline().crop(photo, to: nearlyWhole, turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource != nil)
        #expect(!cropped.studioSourceIsCrop)
    }

    /// A sleeve's tip touching the bottom edge (30 of its 400 pixels) is still the whole piece.
    @Test func aSleeveTipTouchingOneEdgeIsStillWhole() async throws {
        let photo = try visionPhoto(
            piece: CGRect(x: 30, y: 30, width: 340, height: 340),
            tip: CGRect(x: 180, y: 370, width: 30, height: 30)
        )

        let cropped = try await pipeline().crop(photo, to: ItemBox(x0: 0, y0: 0, x1: 1000, y1: 1000), turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource != nil)
    }

    /// A hem running along the bottom edge (340 of its 400 pixels): the frame cut the piece off there.
    @Test func aHemRunningAlongAnEdgeIsNotKept() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 30, y: 60, width: 340, height: 340))

        let cropped = try await pipeline().crop(photo, to: ItemBox(x0: 0, y0: 0, x1: 1000, y1: 1000), turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
    }

    /// Cut off by the frame on two sides, or a person reaching top and bottom: not the whole piece.
    @Test func aPieceReachingTwoEdgesIsNotKept() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 0, y: 0, width: 340, height: 340))

        let cropped = try await pipeline().crop(
            photo,
            to: ItemBox(x0: 0, y0: 0, x1: 1000, y1: 1000),
            turn: .upright
        )

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
    }

    /// What was lifted reaches past the box (here 5% of it): it may carry what the piece lies on.
    @Test func aCutoutSpillingPastTheBoxIsNotKept() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 10, y: 30, width: 360, height: 340))
        let box = ItemBox(x0: 100, y0: 40, x1: 960, y1: 960)

        let cropped = try await pipeline().crop(photo, to: box, turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
    }

    /// A face or a body anywhere in the photo, or detectors that failed, veto keeping the cutout: the person may have
    /// been lifted with the garment. The reason is still given.
    @Test(arguments: [PeopleInPhoto.face, .human, .unknown])
    func aCloseUpWithSomeoneInItIsNotKept(people: PeopleInPhoto) async throws {
        let photo = try visionPhoto(piece: CGRect(x: 30, y: 30, width: 340, height: 340))
        let asked = OSAllocatedUnfairLock(initialState: [CGSize]())
        let pipeline = ImagePipeline(findPeople: { image in
            asked.withLock { $0.append(CGSize(width: image.width, height: image.height)) }
            return people
        })

        let cropped = try await pipeline.crop(photo, to: nearlyWhole, turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
        #expect(asked.withLock { $0 } == [CGSize(width: Self.side, height: Self.side)], "asked about the whole photo")
    }

    /// Whole within the padded box, but a sleeve lies in its margin, outside what would be sent: the upload would
    /// cut it off.
    @Test func aCloseUpReachingPastTheUploadIsNotKept() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 6, y: 30, width: 364, height: 340))

        let cropped = try await pipeline().crop(photo, to: nearlyWhole, turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
    }

    /// The repair joins a gray mat to the indigo piece Vision found (a third of what's lifted): it may be the floor,
    /// so it's never offered. Repair that only mends the piece's own edge (4% here) keeps it.
    @Test func aCloseUpTheRepairJoinedAMatToIsNotKept() async throws {
        let piece = CGRect(x: 60, y: 60, width: 280, height: 280)
        let onMat = try visionPhoto(piece: piece, mat: CGRect(x: 20, y: 20, width: 360, height: 360), mended: true)
        let edgeMended = try visionPhoto(
            piece: CGRect(x: 30, y: 30, width: 340, height: 340),
            found: [CGRect(x: 33, y: 33, width: 334, height: 334)],
            mended: true
        )

        let matted = try await pipeline().crop(onMat, to: nearlyWhole, turn: .upright)
        let mended = try await pipeline().crop(edgeMended, to: nearlyWhole, turn: .upright)

        #expect(matted.isTooClose)
        #expect(matted.studioSource == nil)
        #expect(mended.isTooClose)
        #expect(mended.studioSource != nil)
    }

    /// Only clutter was lifted (a strip at the edge, outside the box): nothing is cut out, but a box over nearly the
    /// whole photo still says why there's no studio photo.
    @Test func aCloseUpWithOnlyClutterLiftedSaysWhy() async throws {
        let clutter = CGRect(x: 0, y: 0, width: 3, height: Self.side)
        let photo = try visionPhoto(piece: CGRect(x: 30, y: 30, width: 340, height: 340), found: [clutter])

        let close = try await pipeline().crop(photo, to: nearlyWhole, turn: .upright)
        let normal = try await pipeline().crop(photo, to: ItemBox(x0: 240, y0: 240, x1: 760, y1: 760), turn: .upright)

        #expect(close.isTooClose)
        #expect(close.studioSource == nil)
        #expect(!normal.isTooClose)
    }

    /// Two separate things lifted in the box (the piece and a hand, or two pieces): no source, the reason still given.
    @Test func twoThingsLiftedInACloseUpAreNotKept() async throws {
        let photo = try visionPhoto(
            piece: CGRect(x: 30, y: 30, width: 340, height: 340),
            found: [CGRect(x: 30, y: 30, width: 200, height: 340), CGRect(x: 240, y: 30, width: 130, height: 340)]
        )

        let cropped = try await pipeline().crop(photo, to: nearlyWhole, turn: .upright)

        #expect(cropped.isTooClose)
        #expect(cropped.studioSource == nil)
    }

    /// Nobody only when both detectors answered and found no one; a detector with no results can't rule anyone out.
    @Test func peopleAreRuledOutOnlyWhenBothDetectorsAnswered() {
        #expect(ImagePipeline.people(faces: 0, humans: 0) == .nobody)
        #expect(ImagePipeline.people(faces: 1, humans: 0) == .face)
        #expect(ImagePipeline.people(faces: 0, humans: 2) == .human)
        #expect(ImagePipeline.people(faces: nil, humans: 0) == .unknown)
        #expect(ImagePipeline.people(faces: 0, humans: nil) == .unknown)
        #expect(ImagePipeline.people(faces: nil, humans: nil) == .unknown)
    }

    @Test func aPieceInANormalBoxIsSentAsBefore() async throws {
        let photo = try visionPhoto(piece: CGRect(x: 100, y: 100, width: 200, height: 200))
        let box = ItemBox(x0: 240, y0: 240, x1: 760, y1: 760)

        let cropped = try await pipeline().crop(photo, to: box, turn: .upright)

        #expect(!cropped.isTooClose)
        #expect(cropped.studioSource != nil)
    }
}
