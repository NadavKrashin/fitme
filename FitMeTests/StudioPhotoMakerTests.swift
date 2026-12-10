import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// When a studio photo is sent, and what happens to it when it can't be put where it belongs.
@MainActor
struct StudioPhotoMakerTests {
    let container = try! Persistence.makeInMemoryContainer()

    private let phone = Data("cutout".utf8)
    private let source = Data("source".utf8)
    private let consent = ConsentBox(.allowed, studio: .allowed)

    /// A draft waiting for its studio photo, saved.
    private func pendingDraft() throws -> CaptureDraft {
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.status = .ready
        container.mainContext.insert(draft)
        draft.startStudio(phoneCutout: phone, source: source)
        try container.mainContext.save()
        return draft
    }

    enum Change: Sendable {
        case discarded
        case shopPhoto
    }

    /// Codex review: signing can wait on App Attest. A draft discarded, or given a shop's photo, meanwhile is never
    /// uploaded: not on the first send, and not when the proxy asks for it to be signed again.
    @Test(arguments: [(1, Change.discarded), (2, .discarded), (1, .shopPhoto), (2, .shopPhoto)])
    func aPhotoThatChangesWhileItsSignedIsNeverUploaded(changedAtSigning: Int, change: Change) async throws {
        let draft = try pendingDraft()
        let id = draft.draftID
        let container = container
        let access = SigningAccess { signing in
            guard signing == changedAtSigning else { return }
            await MainActor.run {
                let context = container.mainContext
                let found = try? context
                    .fetch(FetchDescriptor<CaptureDraft>(predicate: #Predicate { $0.draftID == id }))
                for draft in found ?? [] {
                    switch change {
                    case .discarded: context.delete(draft)
                    case .shopPhoto: draft.startStudio(phoneCutout: Data("shop".utf8), source: Data("shop".utf8))
                    }
                }
                try? context.save()
            }
        }
        let replayed = #"{"type":"error","error":{"type":"assertion_replayed","message":"Sign it again."}}"#
        let drawn = #"{"image":"\#(Data([0xFF, 0xD8]).base64EncodedString())"}"#
        let transport = ScriptedTransport(["/v1/studio": [(409, replayed), (200, drawn)]])
        let maker = try StudioPhotoMaker(
            renderer: ProxyStudio(
                endpoint: #require(URL(string: "https://proxy.test/v1/studio")),
                access: access,
                transport: transport,
                consent: consent
            ),
            consent: consent,
            processor: FakePhotoProcessor(),
            activity: FakeAppActivity(),
            context: container.mainContext
        )
        let job = try #require(maker.job(for: draft, id: id, category: nil, name: nil, colors: []))

        await maker.draw([job])

        // Signed once and sent once (refused as replayed) before the change, or never sent at all.
        #expect(await transport.requests.count == changedAtSigning - 1)
        #expect(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).allSatisfy { $0.studioCutout == nil })
    }

    /// Codex review: a lookup that fails isn't a deleted piece. The job isn't dropped as if the piece were gone: it
    /// stays unfinished (Undo leaves it pending), and the next launch sends it again.
    @Test func aFailedLookupLeavesThePieceToSettleAtTheNextLaunch() async throws {
        let draft = try pendingDraft()
        let maker = StudioPhotoMaker(
            renderer: FakeStudio(),
            consent: consent,
            processor: FakePhotoProcessor(),
            activity: FakeAppActivity(),
            context: container.mainContext,
            lookUp: { _ in throw LookupFailed() }
        )
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        #expect(!maker.mayStart(job))
        maker.land(StudioPhotoMaker.Outcome(id: job.id, fingerprint: job.fingerprint, cutout: Data("studio".utf8)))

        #expect(draft.studioState == .pending)
        #expect(draft.cutout == phone)
        maker.settleRestored(draft, id: job.id)
        #expect(draft.studioState == .pending, "still unfinished, not settled as if it were dropped")
        let studio = FakeStudio()
        let nextLaunch = CaptureModel(
            processor: FakePhotoProcessor(),
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: consent,
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: container.mainContext
        )
        await nextLaunch.resumePending()
        #expect(studio.requests.count == 1)
        #expect(draft.studioState == .done)
    }
}

// MARK: - Crops saved before they were looked at for faces

extension StudioPhotoMakerTests {
    private func maker(studio: FakeStudio, processor: FakePhotoProcessor) -> StudioPhotoMaker {
        StudioPhotoMaker(
            renderer: studio,
            consent: consent,
            processor: processor,
            activity: FakeAppActivity(),
            context: container.mainContext
        )
    }

    /// A crop saved before the pipeline looked for faces in crops is looked at right before it's sent, from wherever
    /// the send starts. One that may show a face (or that the detector didn't answer for) is never sent, keeps the
    /// phone's photo, and isn't offered again.
    @Test(arguments: [true, false])
    func aSavedCropIsLookedAtForFacesBeforeItsSent(mayShowFace: Bool) async throws {
        let draft = CaptureDraft(originalImage: Data([1]))
        container.mainContext.insert(draft)
        draft.startStudio(phoneCutout: phone, source: source, sourceIsCrop: true)
        try container.mainContext.save()
        let studio = FakeStudio()
        let processor = FakePhotoProcessor(cropMayShowFace: mayShowFace)
        let maker = maker(studio: studio, processor: processor)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(processor.cropsChecked.withLock { $0 } == [source])
        if mayShowFace {
            #expect(studio.requests.isEmpty)
            #expect(draft.studioState == .notEligible)
            #expect(draft.studioSource == nil)
            #expect(draft.cutout == phone)
            #expect(!draft.offersStudioPhoto(canMake: true), "no send by hand for it")
        } else {
            #expect(studio.requests.map(\.sourceJPEG) == [source])
            #expect(draft.studioState == .done)
        }
    }

    /// The same for a closet piece asked for by hand (Make a studio photo).
    @Test func aClosetPiecesSavedCropWithAFaceIsNotSent() async throws {
        let record = ItemRecord(
            item: Item(id: "i1", name: "Tee", category: .top, colors: [], formality: 2, warmth: 1),
            cutout: phone
        )
        container.mainContext.insert(record)
        record.startStudio(phoneCutout: phone, source: source, sourceIsCrop: true)
        record.studioState = .failed
        try container.mainContext.save()
        let studio = FakeStudio()
        let maker = maker(studio: studio, processor: FakePhotoProcessor(cropMayShowFace: true))
        let job = try #require(maker.job(for: record, id: record.itemID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(studio.requests.isEmpty)
        #expect(record.studioState == .notEligible)
        #expect(!record.offersStudioPhoto(canMake: true))
    }

    /// A cut-out source holds only what was lifted, and isn't looked at for faces.
    @Test func aCutOutSourceIsNotLookedAtForFaces() async throws {
        let draft = try pendingDraft()
        let studio = FakeStudio()
        let processor = FakePhotoProcessor(cropMayShowFace: true)
        let maker = maker(studio: studio, processor: processor)
        let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))

        await maker.draw([job])

        #expect(processor.cropsChecked.withLock { $0 }.isEmpty)
        #expect(studio.requests.count == 1)
        #expect(draft.studioState == .done)
    }
}

private struct LookupFailed: Error {}

/// Signs every request, running `onSigning` with how many signings there have been, before it answers.
private final class SigningAccess: ClaudeAccess {
    let endpoint = URL(string: "https://proxy.test/v1/messages")!
    private let signings = OSAllocatedUnfairLock(initialState: 0)
    private let onSigning: @Sendable (Int) async -> Void

    init(onSigning: @escaping @Sendable (Int) async -> Void) {
        self.onSigning = onSigning
    }

    func headers(for _: Data) async throws -> [String: String] {
        let signing = signings.withLock { count in
            count += 1
            return count
        }
        await onSigning(signing)
        return ["x-api-key": "signed \(signing)"]
    }

    func forgetDevice(rejected _: [String: String]) async -> Bool {
        true
    }
}
