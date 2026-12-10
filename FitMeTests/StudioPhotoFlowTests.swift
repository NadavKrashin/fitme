import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// Studio photos for new pieces: drawn after tagging, checked, kept beside the phone's photo, and landing on the closet
/// piece when the draft was added before the drawing came back.
@MainActor
struct StudioPhotoFlowTests {
    let container = try! Persistence.makeInMemoryContainer()

    func model(
        studio: FakeStudio?,
        consent: AIConsent = .allowed,
        processor: FakePhotoProcessor = FakePhotoProcessor(hasStudioSource: true),
        consentBox: ConsentBox? = nil
    ) -> CaptureModel {
        CaptureModel(
            processor: processor,
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: consentBox ?? ConsentBox(.allowed, studio: consent),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: "product-image"),
            context: container.mainContext
        )
    }

    func drafts() throws -> [CaptureDraft] {
        try container.mainContext.fetch(FetchDescriptor<CaptureDraft>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    func records() throws -> [ItemRecord] {
        try container.mainContext.fetch(FetchDescriptor<ItemRecord>())
    }

    private let phone = Data("cutout".utf8) + Data([1])
    private let studioPhoto = Data("studio".utf8) + Data("drawn".utf8) + Data("source".utf8) + Data([1])

    @Test func theStudioPhotoIsShownAndThePhonesIsKept() async throws {
        let studio = FakeStudio()
        await model(studio: studio).importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .done)
        #expect(draft.cutout == studioPhoto)
        #expect(draft.studioCutout == studioPhoto)
        #expect(draft.originalCutout == phone)
        #expect(draft.isShowingStudio)
        // Tags stay the phone's; so do the colors, as this fake drawing has no pixels to measure.
        #expect(draft.proposedItem.colors.first?.hex == "#1F2A44")
        let request = try #require(studio.requests.first)
        #expect(request.sourceJPEG == Data("source".utf8) + Data([1]))
        #expect(request.background == .white)
        #expect(request.name == "Navy crewneck sweater")
        #expect(request.category == .top)
    }

    @Test(arguments: [
        ClaudeError.api(status: 502, type: "api_error", message: nil),
        .api(status: 429, type: "allowance_exceeded", message: nil),
        .api(status: 503, type: "daily_cap", message: nil),
    ])
    func whenNoStudioPhotoComesTheIsPhonesKept(error: ClaudeError) async throws {
        await model(studio: FakeStudio(error: error)).importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .failed)
        #expect(draft.cutout == phone)
        #expect(draft.studioCutout == nil)
        #expect(draft.status == .ready)
    }

    @Test func aDrawingWithNothingToCutOutIsNotUsed() async throws {
        await model(studio: FakeStudio(), processor: FakePhotoProcessor(hasStudioSource: true, rejectsStudio: true))
            .importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .failed)
        #expect(draft.cutout == phone)
    }

    /// The judge's verdict decides, before anything is cut out: a drawing it calls another piece, or one it couldn't
    /// judge, never reaches the draft, and the phone's version stays with a retry offered.
    @Test(arguments: [StudioVerdict.different(["pockets"]), .unavailable])
    func aDrawingTheJudgeDidntPassIsNotUsed(verdict: StudioVerdict) async throws {
        let processor = FakePhotoProcessor(hasStudioSource: true)
        await model(studio: FakeStudio(verdict: verdict), processor: processor)
            .importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .failed)
        #expect(draft.cutout == phone)
        #expect(draft.studioCutout == nil)
        #expect(processor.studioCutouts.withLock { $0 } == 0, "a rejected drawing isn't cut out")
    }

    @Test(arguments: [AIConsent.notAsked, .declined])
    func withoutPermissionNothingIsSent(consent: AIConsent) async throws {
        let studio = FakeStudio()
        await model(studio: studio, consent: consent).importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(studio.requests.isEmpty)
        #expect(draft.studioState == nil, "not tried, so it can be once allowed")
        #expect(draft.cutout == phone)
    }

    @Test func withClaudeOffNothingIsSentEvenIfStudioPhotosWereAllowed() async throws {
        let studio = FakeStudio()
        await model(studio: studio, consentBox: ConsentBox(.declined, studio: .allowed))
            .importPhotos(loaders([Data([1])]))
        #expect(studio.requests.isEmpty)
        #expect(try drafts().first?.studioState == nil)
    }

    /// Codex review: whether the source is a crop is carried with it, not guessed later from the flattened JPEG. A
    /// cutout's redraw is checked against the phone's cutout (the piece's own pixels), a crop's against the crop.
    @Test(arguments: [true, false])
    func theDrawingIsCheckedAgainstWhatItWasDrawnFrom(sourceIsCrop: Bool) throws {
        let maker = StudioPhotoMaker(
            renderer: FakeStudio(),
            consent: ConsentBox(.allowed, studio: .allowed),
            processor: FakePhotoProcessor(),
            activity: FakeAppActivity(),
            context: container.mainContext
        )
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.startStudio(phoneCutout: phone, source: Data("crop".utf8), sourceIsCrop: sourceIsCrop)

        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        #expect(job.reference == (sourceIsCrop ? .crop(Data("crop".utf8)) : .piece(phone)))
        #expect(draft.studioSourceIsCrop == sourceIsCrop)
    }

    @Test func theGateRefusesWithoutPermissionWhoeverAsks() async {
        let studio = FakeStudio()
        let gated = ConsentGatedStudio(inner: studio, consent: ConsentBox(.allowed, studio: .declined))
        let request = StudioRequest(sourceJPEG: Data([1]), background: .white, category: nil, name: nil)
        await #expect(throws: StudioPhotoError.consentNeeded) { try await gated.render(request) }
        #expect(studio.requests.isEmpty)
    }

    @Test func aPieceThatWasntFoundIsNotEligible() async throws {
        let studio = FakeStudio()
        await model(studio: studio, processor: FakePhotoProcessor()).importPhotos(loaders([Data([1])]))

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .notEligible)
        #expect(studio.requests.isEmpty)
    }

    @Test func aBuildWithoutStudioPhotosLeavesThemUntried() async throws {
        await model(studio: nil).importPhotos(loaders([Data([1])]))
        #expect(try drafts().first?.studioState == nil)
    }

    @Test func photosWaitingForTheQuestionAreSentOnceItsAYes() async throws {
        let studio = FakeStudio()
        let consent = ConsentBox(.allowed, studio: .notAsked)
        let capture = model(studio: studio, consentBox: consent)
        await capture.importPhotos(loaders([Data([1]), Data([2])]))
        #expect(studio.requests.isEmpty)

        consent.studio = .allowed
        await capture.makeWaitingStudioPhotos()

        #expect(studio.requests.count == 2)
        #expect(try drafts().allSatisfy { $0.studioState == .done })
    }

    @Test func aDrawingThatArrivesAfterAddToClosetLandsOnThePiece() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }

        let draft = try #require(try drafts().first)
        #expect(draft.studioState == .pending)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        #expect(record.cutout == phone)
        #expect(record.studioState == .pending)

        studio.releaseAll()
        await importing.value

        #expect(record.studioState == .done)
        #expect(record.cutout == studioPhoto)
        #expect(record.originalCutout == phone)
    }

    @Test func aDrawingForADiscardedPhotoIsDropped() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }

        try capture.discard(#require(try drafts().first))
        studio.releaseAll()
        await importing.value

        #expect(try drafts().isEmpty)
        #expect(try records().isEmpty)
    }

    @Test func aDrawingForAPhotoReplacedByTheShopsIsDropped() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)

        try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: shopPage,
            for: record
        )
        studio.releaseAll()
        await importing.value

        #expect(record.cutout == Data("cutout".utf8) + Data("product-image".utf8))
        #expect(record.studioState == .notEligible)
        #expect(record.studioCutout == nil)
    }

    @Test func theShopsPhotoResetsTheStudioPhotoAndUndoBringsItBack() async throws {
        let capture = model(studio: FakeStudio())
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)

        let change = try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: shopPage,
            for: record
        )
        #expect(record.studioState == .notEligible)
        #expect(record.studioCutout == nil && record.originalCutout == nil && record.studioSource == nil)

        capture.restore(record, to: change.previous)
        #expect(record.studioState == .done)
        #expect(record.cutout == studioPhoto)
        #expect(record.originalCutout == phone)
    }

    @Test func theOwnerSwitchesBetweenTheStudioPhotoAndTheirs() async throws {
        let capture = model(studio: FakeStudio())
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)

        capture.showStudio(false, for: draft)
        #expect(draft.cutout == phone)
        #expect(!draft.isShowingStudio)

        // Added with their own photo, the piece can still switch to the studio one.
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        #expect(record.cutout == phone)
        capture.showStudio(true, for: record)
        #expect(record.cutout == studioPhoto)
    }

    /// The last run was closed while their drawings were on their way: each is sent again, and lands.
    @Test func pendingDrawingsAreSentAgainWhenTheAppStartsAgain() async throws {
        let source = Data("source".utf8) + Data([1])
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.status = .ready
        draft.startStudio(phoneCutout: phone, source: source)
        draft.studioState = .pending
        let record = ItemRecord(
            item: Item(id: "i1", name: "Tee", category: .top, colors: [], formality: 2, warmth: 1),
            cutout: phone
        )
        record.startStudio(phoneCutout: phone, source: source)
        record.studioState = .pending
        container.mainContext.insert(draft)
        container.mainContext.insert(record)
        try container.mainContext.save()
        let studio = FakeStudio()

        await model(studio: studio).resumePending()

        #expect(studio.requests.count == 2)
        #expect(Set(studio.requests.map(\.sourceJPEG)) == [source])
        for piece in [draft, record] as [any StudioPhotoHolding] {
            #expect(piece.studioState == .done)
            #expect(piece.studioResent == nil)
            #expect(piece.studioFailure == nil)
        }
    }

    @Test func aClosetPieceWhoseDrawingFailedCanTryAgain() async throws {
        let studio = FakeStudio(error: .api(status: 502, type: "api_error", message: nil))
        let capture = model(studio: studio)
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        #expect(record.studioState == .failed)

        studio.fail(with: nil)
        await capture.makeStudioPhoto(for: record)

        #expect(record.studioState == .done)
        #expect(record.cutout == studioPhoto)
        #expect(studio.requests.last?.name == "Navy crewneck sweater")
    }

    @Test func piecesFromBeforeStudioPhotosAreNotTouched() async {
        let studio = FakeStudio()
        let record = ItemRecord(
            item: Item(id: "old", name: "Old tee", category: .top, colors: [], formality: 2, warmth: 1),
            cutout: phone
        )
        container.mainContext.insert(record)
        let capture = model(studio: studio)

        await capture.makeStudioPhoto(for: record)
        await capture.makeWaitingStudioPhotos()

        #expect(studio.requests.isEmpty)
        #expect(record.cutout == phone)
        #expect(record.studioState == nil)
    }

    var shopPage: ProductPage {
        // The snapshot has a photo, so it always parses.
        ProductPage(snapshot: PageSnapshot(
            url: "https://shop.test/p/tee",
            title: "Tee",
            jsonLD: [#"{"@type":"Product","name":"Plain tee","image":"https://shop.test/p.jpg"}"#],
            meta: [:],
            images: []
        ))!
    }
}

// MARK: - The queue, the shared limit and Undo

extension StudioPhotoFlowTests {
    /// Codex review: in a bulk import, a photo discarded while its drawing waits for a free slot is never sent.
    @Test func aQueuedDrawingForADiscardedPhotoIsNeverSent() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1]), Data([2]), Data([3]), Data([4])])) }
        await waitUntil { studio.held == StudioPhotoMaker.concurrency }
        await waitUntil { (try? drafts().count { $0.studioState == .pending }) == 4 }

        let sent = Set(studio.requests.map(\.sourceJPEG))
        let waiting = try #require(try drafts().first { !sent.contains($0.studioSource ?? Data()) })
        capture.discard(waiting)
        studio.releaseAll()
        await importing.value

        #expect(studio.requests.count == StudioPhotoMaker.concurrency)
        #expect(try drafts().allSatisfy { $0.studioState == .done })
    }

    /// Codex review: every redraw shares one limit, so two imports at once (or an import and a retry) never send more
    /// than three photos at a time.
    @Test func twoImportsAtOnceShareTheLimit() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let first = Task { await capture.importPhotos(loaders([Data([1]), Data([2]), Data([3])])) }
        let second = Task { await capture.importPhotos(loaders([Data([4]), Data([5]), Data([6])])) }
        await waitUntil { (try? drafts().count { $0.studioState == .pending }) == 6 }
        await waitUntil { studio.held == StudioPhotoMaker.concurrency }
        // Give a second, separate limit every chance to start more.
        for _ in 0 ..< 2000 {
            await Task.yield()
        }

        #expect(studio.held == StudioPhotoMaker.concurrency)
        studio.releaseAll()
        await first.value
        await second.value
        #expect(studio.mostAtOnce <= StudioPhotoMaker.concurrency)
        #expect(try drafts().allSatisfy { $0.studioState == .done })
    }

    /// Codex review: Undo of a shop photo can put back "pending" after its drawing came back and was dropped; with
    /// nothing on its way, it's a failure that can be tried again, not a wait forever.
    @Test func undoAfterTheDrawingWasDroppedMakesItRetryable() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        let change = try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: shopPage,
            for: record
        )
        studio.releaseAll()
        await importing.value

        capture.restore(record, to: change.previous)

        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .interrupted)
        #expect(record.cutout == phone)
    }

    /// While the drawing is still on its way, Undo keeps it pending, and it lands.
    @Test func undoWhileTheDrawingIsOnItsWayLetsItLand() async throws {
        let studio = FakeStudio()
        studio.hold()
        let capture = model(studio: studio)
        let importing = Task { await capture.importPhotos(loaders([Data([1])])) }
        await waitUntil { studio.held == 1 }
        let draft = try #require(try drafts().first)
        capture.confirm(draft, as: draft.proposedItem)
        let record = try #require(try records().first)
        let change = try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: shopPage,
            for: record
        )

        capture.restore(record, to: change.previous)
        #expect(record.studioState == .pending)
        studio.releaseAll()
        await importing.value

        #expect(record.studioState == .done)
        #expect(record.cutout == studioPhoto)
    }
}
