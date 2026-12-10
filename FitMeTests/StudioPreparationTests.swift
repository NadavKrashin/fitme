import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// The studio request and its reference, built in one place for the app and the ingestion runner: the same as
/// `StudioPhotoMaker` built them before, for a cutout source and for a crop source.
@MainActor
struct StudioPreparationTests {
    let container = try! Persistence.makeInMemoryContainer()

    private let phone = Data("cutout".utf8)
    private let source = Data("source".utf8)
    /// A cream (OKLab lightness above 0.78), so the piece goes on gray.
    private let cream = [ItemColor(hex: "#EDE6D6", proportion: 0.9)]
    private let navy = [ItemColor(hex: "#1F2A44", proportion: 1)]

    @Test func aCutoutSourceIsCheckedAgainstThePhonesCutout() {
        let prepared = StudioRequest.prepared(
            from: StudioSource(image: source, isCrop: false, phoneCutout: phone, neckline: .lapel),
            category: .outerwear,
            name: "Cream shearling jacket",
            colors: cream
        )

        #expect(prepared.request.sourceJPEG == source)
        #expect(prepared.request.background == .lightGray)
        #expect(prepared.request.category == .outerwear)
        #expect(prepared.request.name == "Cream shearling jacket")
        #expect(prepared.request.neckline == .lapel)
        #expect(prepared.reference == .piece(phone))
    }

    @Test func aCropSourceIsCheckedAgainstTheCrop() {
        let prepared = StudioRequest.prepared(
            from: StudioSource(image: source, isCrop: true, phoneCutout: phone, neckline: nil),
            category: nil,
            name: "",
            colors: navy
        )

        #expect(prepared.request.sourceJPEG == source)
        #expect(prepared.request.background == .white)
        #expect(prepared.request.category == nil)
        #expect(prepared.request.name == nil, "an empty name isn't sent")
        #expect(prepared.request.neckline == nil)
        #expect(prepared.reference == .crop(source))
    }

    @Test func aCutoutSourceWithoutThePhonesCutoutIsCheckedAgainstTheSource() {
        let prepared = StudioRequest.prepared(
            from: StudioSource(image: source, isCrop: false, phoneCutout: nil, neckline: .crew),
            category: .top,
            name: nil,
            colors: navy
        )

        #expect(prepared.reference == .crop(source))
    }

    /// The maker sends what the shared preparation builds, from the draft's own fields.
    @Test(arguments: [false, true])
    func theMakersJobIsThePreparedRequest(sourceIsCrop: Bool) throws {
        let consent = ConsentBox(.allowed, studio: .allowed)
        let maker = StudioPhotoMaker(
            renderer: FakeStudio(),
            consent: consent,
            processor: FakePhotoProcessor(),
            activity: FakeAppActivity(),
            context: container.mainContext
        )
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.startStudio(phoneCutout: phone, source: source, sourceIsCrop: sourceIsCrop, neckline: .boat)

        let job = try #require(maker.job(
            for: draft,
            id: draft.draftID,
            category: .top,
            name: "Striped sweatshirt",
            colors: cream
        ))

        #expect(job.request.sourceJPEG == source)
        #expect(job.request.background == .lightGray)
        #expect(job.request.category == .top)
        #expect(job.request.name == "Striped sweatshirt")
        #expect(job.request.neckline == .boat)
        #expect(job.reference == (sourceIsCrop ? .crop(source) : .piece(phone)))
    }
}
