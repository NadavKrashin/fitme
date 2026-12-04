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
            context: container.mainContext
        )
        let job = try #require(maker.job(for: draft, id: id, category: nil, name: nil, colors: []))

        let outcome = await maker.draw(job)

        // Signed once and sent once (refused as replayed) before the change, or never sent at all.
        #expect(await transport.requests.count == changedAtSigning - 1)
        #expect(outcome?.cutout == nil)
    }

    /// Codex review: a lookup that fails isn't a deleted piece. The job isn't dropped as if the piece were gone: it
    /// stays unfinished (Undo leaves it pending), and the next launch settles it as failed, to try again.
    @Test func aFailedLookupLeavesThePieceToSettleAtTheNextLaunch() throws {
        let draft = try pendingDraft()
        let maker = StudioPhotoMaker(
            renderer: FakeStudio(),
            consent: consent,
            processor: FakePhotoProcessor(),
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
        maker.failInterrupted()
        #expect(draft.studioState == .failed)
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
