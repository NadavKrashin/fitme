import DeviceCheck
import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// Why a piece's studio photo failed, and the note that says so under it: the owner asked for the reason, "user
/// friendly", after every piece failed with the same sentence.
@MainActor
struct StudioFailureTests {
    let container = try! Persistence.makeInMemoryContainer()

    private let phone = Data("cutout".utf8)
    private let source = Data("source".utf8)
    private let consent = ConsentBox(.allowed, studio: .allowed)

    struct Case: Sendable, CustomTestStringConvertible {
        let error: any Error
        let kind: StudioFailure?
        var testDescription: String {
            "\(error) -> \(kind?.rawValue ?? "nil")"
        }
    }

    private struct SomethingElse: Error {}

    @Test(arguments: [
        Case(error: StudioPhotoError.judgedDifferent(["pockets"]), kind: .mismatch),
        Case(error: StudioPhotoError.judgedDifferent(["color", "insufficient_evidence"]), kind: .mismatch),
        Case(error: StudioPhotoError.judgedDifferent(["insufficient_evidence"]), kind: .unsure),
        Case(error: StudioPhotoError.judgedDifferent([]), kind: .unsure),
        Case(error: StudioPhotoError.backgroundChanged, kind: .unusable),
        Case(error: StudioPhotoError.noPiece, kind: .unusable),
        Case(error: StudioPhotoError.noImage, kind: .unusable),
        Case(error: ImagePipelineError.unreadableImage, kind: .unusable),
        Case(error: ImagePipelineError.encodingFailed, kind: .unusable),
        Case(error: ClaudeError.api(status: 503, type: "daily_cap", message: nil), kind: .limitToday),
        Case(error: ClaudeError.api(status: 429, type: "allowance_exceeded", message: nil), kind: .limitMonth),
        Case(error: ClaudeError.api(status: 503, type: "ai_paused", message: nil), kind: .paused),
        Case(error: StudioPhotoError.judgeUnavailable, kind: .unavailable),
        Case(error: URLError(.notConnectedToInternet), kind: .unavailable),
        Case(error: ClaudeError.api(status: 502, type: "api_error", message: nil), kind: .unavailable),
        Case(error: ClaudeError.api(status: 429, type: "rate_limit_error", message: nil), kind: .unavailable),
        Case(error: ClaudeError.api(status: 400, type: "invalid_request_error", message: nil), kind: nil),
        Case(error: ClaudeError.api(status: 413, type: "request_too_large", message: nil), kind: nil),
        Case(error: ClaudeError.api(status: 401, type: "attestation_failed", message: nil), kind: nil),
        Case(error: ClaudeError.api(status: 401, type: "attestation_required", message: nil), kind: nil),
        Case(error: DCError(.serverUnavailable), kind: nil),
        Case(error: StudioPhotoError.consentNeeded, kind: nil),
        Case(error: StudioPhotoError.notWanted, kind: nil),
        Case(error: SomethingElse(), kind: nil),
    ])
    func eachErrorGivesItsKind(_ test: Case) {
        #expect(StudioPhotoMaker.failure(for: test.error) == test.kind)
    }

    /// The owner's words, one per kind.
    @Test(arguments: [
        (StudioFailure?.some(.mismatch), "The studio photo didn't match your piece, so your photo is kept."),
        (
            .unsure,
            "FitMe couldn't tell if the studio photo showed your piece, so your photo is kept. It works best with the "
                + "whole piece in the picture, on its own."
        ),
        (.unusable, "The studio photo didn't come out clean, so your photo is kept."),
        (.limitToday, "Studio photos were at the day's limit, so your photo is kept."),
        (.limitMonth, "The month's studio photos were used up, so your photo is kept. More come on the 1st."),
        (.paused, "Studio photos were paused, so your photo is kept."),
        (.unavailable, "The studio wasn't available, so your photo is kept. Try again."),
        (.interrupted, "The studio photo wasn't finished. Your photo is kept."),
        (nil, "Couldn't make a studio photo. Your photo is kept."),
    ])
    func theNoteSaysWhy(kind: StudioFailure?, note: String) {
        let draft = failedDraft(kind?.rawValue)
        #expect(draft.studioNote(canMake: true) == note)
    }

    @Test func aKindThisBuildDoesntKnowGivesTheSentenceFromBefore() {
        #expect(failedDraft("seenByALaterBuild").studioNote(canMake: true)
            == "Couldn't make a studio photo. Your photo is kept.")
    }

    @Test func noNoteWhereThereWasNone() {
        #expect(failedDraft(StudioFailure.mismatch.rawValue).studioNote(canMake: false) == nil, "can't make one")
        let nothingToDrawFrom = failedDraft(StudioFailure.mismatch.rawValue)
        nothingToDrawFrom.studioSource = nil
        #expect(nothingToDrawFrom.studioNote(canMake: true) == nil)
    }

    private func failedDraft(_ failure: String?) -> CaptureDraft {
        let draft = CaptureDraft(originalImage: Data([1]))
        draft.startStudio(phoneCutout: phone, source: source)
        draft.studioState = .failed
        draft.studioFailure = failure
        return draft
    }

    /// A drawing the judge turns down says so; a retry clears the reason while it's drawn, and sets its own.
    @Test func eachTryLeavesItsOwnReason() async throws {
        let draft = CaptureDraft(originalImage: Data([1]))
        container.mainContext.insert(draft)
        draft.startStudio(phoneCutout: phone, source: source)
        try container.mainContext.save()
        let studio = FakeStudio(verdict: .different(["neckline"]))
        let maker = StudioPhotoMaker(
            renderer: studio,
            consent: consent,
            processor: FakePhotoProcessor(),
            activity: FakeAppActivity(),
            context: container.mainContext
        )
        func tryOnce() async throws {
            let job = try #require(maker.job(for: draft, id: draft.draftID, category: nil, name: nil, colors: []))
            #expect(draft.studioFailure == nil, "pending again: the last reason no longer holds")
            await maker.draw([job])
        }

        try await tryOnce()
        #expect(draft.studioState == .failed)
        #expect(draft.studioFailureKind == .mismatch)

        studio.fail(with: .api(status: 503, type: "daily_cap", message: nil))
        try await tryOnce()
        #expect(draft.studioState == .failed)
        #expect(draft.studioFailureKind == .limitToday)

        studio.fail(with: nil)
        studio.judge(as: .same)
        try await tryOnce()
        #expect(draft.studioState == .done)
        #expect(draft.studioFailure == nil)
    }

    @Test func aNewPhotoOrADroppedSourceClearsTheReason() {
        let draft = failedDraft(StudioFailure.mismatch.rawValue)
        draft.startStudio(phoneCutout: phone, source: source)
        #expect(draft.studioFailure == nil)

        let dropped = failedDraft(StudioFailure.mismatch.rawValue)
        dropped.dropStudioSource()
        #expect(dropped.studioFailure == nil)

        let accepted = failedDraft(StudioFailure.mismatch.rawValue)
        accepted.acceptStudio(Data("studio".utf8))
        #expect(accepted.studioFailure == nil)
    }
}
