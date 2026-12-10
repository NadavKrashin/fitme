import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

/// Each try at a studio photo carries an attempt, so the proxy can hand back a drawing the phone never received
/// instead of drawing (and counting) it again: the owner asked to hold images "only if it failed reaching the phone".
@MainActor
struct StudioAttemptTests {
    let container = try! Persistence.makeInMemoryContainer()
    let pauses = OSAllocatedUnfairLock(initialState: [Duration]())

    static let source = Data("source".utf8) + Data([1])
    nonisolated static let inProgress = ClaudeError.api(status: 409, type: "studio_in_progress", message: nil)
    nonisolated static let gone = ClaudeError.api(status: 410, type: "attempt_gone", message: nil)
    nonisolated static let mismatch = ClaudeError.api(status: 409, type: "attempt_mismatch", message: nil)

    /// An attempt as a first ask made it, for a piece then called "Navy tee", a top with a crew neck.
    static func firstAsk() -> StudioAttempt {
        StudioAttempt(for: StudioRequest(
            sourceJPEG: source,
            background: .white,
            category: .top,
            name: "Navy tee",
            neckline: .crew
        ))
    }

    /// A closet piece with something to draw from; pending with `attempt` when one is given.
    func record(pending attempt: StudioAttempt? = nil, isPending: Bool = false, resent: Bool? = nil) throws
        -> ItemRecord {
        let record = ItemRecord(
            item: Item(id: "i1", name: "Navy tee", category: .top, colors: [], formality: 2, warmth: 1),
            cutout: Data("cutout".utf8)
        )
        record.startStudio(phoneCutout: Data("cutout".utf8), source: Self.source, neckline: .crew)
        if isPending || attempt != nil {
            record.studioState = .pending
        }
        record.attempt = attempt
        record.studioResent = resent
        container.mainContext.insert(record)
        try container.mainContext.save()
        return record
    }

    func capture(
        _ studio: (any StudioRendering)?,
        context: ModelContext? = nil,
        activity: FakeAppActivity = FakeAppActivity(),
        consent: ConsentBox = ConsentBox(.allowed, studio: .allowed),
        save: @escaping (ModelContext) throws -> Void = { try $0.save() },
        pause: (@Sendable (Duration) async throws -> Void)? = nil
    ) -> CaptureModel {
        let pauses = pauses
        return CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: consent,
            activity: activity,
            transport: RecordingTransport(body: ""),
            context: context ?? container.mainContext,
            saveStudio: save,
            pause: pause ?? { duration in pauses.withLock { $0.append(duration) } }
        )
    }

    /// The piece as it is on disk.
    func onDisk() throws -> ItemRecord {
        try #require(try ModelContext(container).fetch(FetchDescriptor<ItemRecord>()).first)
    }

    /// What the proxy fingerprints, and the attempt: what must be the same on every ask for one attempt.
    static func sent(_ request: StudioRequest) -> [String?] {
        [
            request.attempt,
            request.sourceJPEG.base64EncodedString(),
            request.background.rawValue,
            request.category?.rawValue,
            request.name,
            request.neckline?.rawValue,
        ]
    }

    // MARK: - The first ask

    @Test func aFirstSendCarriesAnAttemptThatIsOnDiskBeforeItGoes() async throws {
        let record = try record()
        let container = container
        let seen = OSAllocatedUnfairLock<String?>(initialState: nil)
        let studio = WatchingStudio(inner: FakeStudio()) { _ in
            let stored = await MainActor.run {
                try? ModelContext(container).fetch(FetchDescriptor<ItemRecord>()).first?.studioAttempt
            }
            seen.withLock { $0 = stored.flatMap(\.self) }
        }

        await capture(studio).makeStudioPhoto(for: record)

        let request = try #require(studio.inner.requests.first)
        let attempt = try #require(request.attempt)
        let stored = try #require(seen.withLock { $0 })
        let decoded = try JSONDecoder().decode(StudioAttempt.self, from: Data(stored.utf8))
        #expect(decoded.id == attempt)
        #expect(decoded.name == "Navy tee" && decoded.category == "top" && decoded.neckline == "crew")
        #expect(decoded.background == request.background.rawValue)
        #expect(record.studioState == .done)
    }

    @Test func aFirstSendWhoseSaveFailsIsntSent() async throws {
        let record = try record()
        let studio = FakeStudio()

        await capture(studio, save: { _ in throw SaveFailed() }).makeStudioPhoto(for: record)

        #expect(studio.requests.isEmpty)
        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .interrupted)
    }

    @Test func aTapAfterARejectedDrawingSendsANewAttempt() async throws {
        let record = try record()
        let studio = FakeStudio(verdict: .different(["color"]))
        let capture = capture(studio)
        await capture.makeStudioPhoto(for: record)
        #expect(record.studioFailureKind == .mismatch)
        #expect(record.attempt == nil, "the proxy answered: the attempt is over")

        studio.judge(as: .same)
        await capture.makeStudioPhoto(for: record)

        let attempts = studio.requests.map(\.attempt)
        #expect(attempts.count == 2)
        #expect(attempts.allSatisfy { $0 != nil })
        #expect(attempts[0] != attempts[1])
    }

    // MARK: - At launch

    @Test func aPendingPieceWithAnAttemptIsAskedAgainForItAsFirstSent() async throws {
        let first = Self.firstAsk()
        let record = try record(pending: first)
        record.name = "Black tee"
        record.category = .outerwear
        try container.mainContext.save()
        let firstRun = FakeStudio()
        firstRun.hold()

        let launching = Task { await capture(firstRun, context: ModelContext(container)).resumePending() }
        await waitUntil { firstRun.held == 1 }
        let sent = try #require(firstRun.requests.first)
        #expect(Self.sent(sent) == [first.id, Self.source.base64EncodedString(), "white", "top", "Navy tee", "crew"])
        #expect(try onDisk().studioResent == nil, "asking again for an attempt isn't a replacement")

        // Closed again with the answer on its way: the next launch asks for it again.
        let nextRun = FakeStudio()
        await capture(nextRun, context: ModelContext(container)).resumePending()
        #expect(nextRun.requests.map(\.attempt) == [first.id])
        firstRun.releaseAll()
        await launching.value
    }

    @Test func aPendingPieceWithAnAttemptIsAskedAgainEvenWhenMarked() async throws {
        let first = Self.firstAsk()
        let record = try record(pending: first, resent: true)
        let studio = FakeStudio()

        await capture(studio).resumePending()

        #expect(studio.requests.map(\.attempt) == [first.id])
        #expect(record.studioState == .done)
    }

    @Test func aPendingPieceFromTheBuildBeforeGetsOneMarkedNewTry() async throws {
        let record = try record(isPending: true)
        let studio = FakeStudio()
        studio.hold()

        let launching = Task { await capture(studio).resumePending() }
        await waitUntil { studio.held == 1 }

        let attempt = try #require(studio.requests.first?.attempt)
        #expect(try onDisk().attempt?.id == attempt)
        #expect(try onDisk().studioResent == true)
        studio.releaseAll()
        await launching.value
        #expect(record.studioState == .done)
    }

    /// Closed again after the launch gave it an attempt, before it was sent: the next launch asks for that attempt,
    /// and doesn't make a second replacement.
    @Test func aPieceFromTheBuildBeforeClosedBeforeItsSendIsAskedForTheAttemptItWasGiven() async throws {
        _ = try record(isPending: true)
        let away = FakeAppActivity()
        away.isInBackground = true
        let firstRun = FakeStudio()
        let launching = Task {
            await capture(firstRun, context: ModelContext(container), activity: away).resumePending()
        }
        await waitUntil { away.waitingCount == 1 }
        let given = try #require(try onDisk().attempt)
        #expect(try onDisk().studioResent == true)

        let nextRun = FakeStudio()
        await capture(nextRun, context: ModelContext(container)).resumePending()

        #expect(firstRun.requests.isEmpty)
        #expect(nextRun.requests.map(\.attempt) == [given.id])
        #expect(try onDisk().studioState == .done)
        launching.cancel()
        await launching.value
    }

    // MARK: - Gone or for another photo

    @Test(arguments: [gone, mismatch])
    func anAttemptGoneIsReplacedOnceMarked(answer: ClaudeError) async throws {
        let first = Self.firstAsk()
        let record = try record(pending: first)
        let studio = FakeStudio()
        studio.answer([answer])

        await capture(studio).resumePending()

        let attempts = studio.requests.map(\.attempt)
        try #require(attempts.count == 2)
        #expect(attempts.first == first.id)
        #expect(attempts.last != first.id && attempts.last != nil)
        #expect(Array(Self.sent(studio.requests[1]).dropFirst()) == Array(Self.sent(studio.requests[0]).dropFirst()))
        #expect(record.studioState == .done)
        #expect(studio.receipts == attempts.suffix(1).compactMap(\.self), "the receipt is for the attempt drawn")
    }

    @Test(arguments: [gone, mismatch])
    func anAttemptGoneWhenItsReplacementWasUsedFails(answer: ClaudeError) async throws {
        let record = try record(pending: Self.firstAsk(), resent: true)
        let studio = FakeStudio()
        studio.answer([answer])

        await capture(studio).resumePending()

        #expect(studio.requests.count == 1)
        #expect(record.studioState == .failed)
        #expect(record.studioFailureKind == .interrupted)
    }

    // MARK: - Still being drawn

    @Test func stillBeingDrawnIsAskedAgainUntilItComes() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([Self.inProgress, Self.inProgress])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 3)
        #expect(Set(studio.requests.map(\.attempt)).count == 1)
        #expect(pauses.withLock { $0 } == [.seconds(5), .seconds(5)])
        #expect(record.studioState == .done)
    }

    @Test func stillBeingDrawnPastTheLimitFailsKeepingTheAttempt() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer(Array(repeating: Self.inProgress, count: 48))

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 48, "about 240 s, past the proxy's 225 s at most")
        #expect(record.studioFailureKind == .unavailable)
        #expect(record.attempt?.id == studio.requests.first?.attempt)
    }

    @Test func calledOffWhileWaitingToAskAgainLandsNothing() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([Self.inProgress])
        let waiting = OSAllocatedUnfairLock(initialState: false)
        let capture = capture(studio, pause: { _ in
            waiting.withLock { $0 = true }
            try await Task.sleep(for: .seconds(3600))
        })

        let making = Task { await capture.makeStudioPhoto(for: record) }
        await waitUntil { waiting.withLock { $0 } }
        making.cancel()
        await making.value

        #expect(studio.requests.count == 1)
        #expect(record.studioState == .pending)
        #expect(record.studioFailure == nil)
        #expect(record.attempt != nil)
    }

    // MARK: - No answer

    @Test func aDroppedConnectionIsAskedAgainOnceWithTheSameAttempt() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([URLError(.networkConnectionLost)])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 2)
        #expect(Set(studio.requests.map(\.attempt)).count == 1)
        #expect(record.studioState == .done)
    }

    @Test func noAnswerTwiceFailsKeepingTheAttemptAndATapAsksForItAgain() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([URLError(.timedOut), URLError(.timedOut)])
        let capture = capture(studio)
        await capture.makeStudioPhoto(for: record)

        #expect(studio.requests.count == 2)
        #expect(record.studioFailureKind == .unavailable)
        let kept = try #require(try onDisk().attempt)
        #expect(kept.id == studio.requests.first?.attempt)
        #expect(studio.receipts.isEmpty, "no answer came: nothing to confirm")

        record.name = "Black tee"
        await capture.makeStudioPhoto(for: record)

        try #require(studio.requests.count == 3)
        #expect(Self.sent(studio.requests[2]) == Self.sent(studio.requests[0]))
        #expect(record.studioState == .done)
    }

    @Test func aCancelledRequestIsntAskedAgainAndStaysPending() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([URLError(.cancelled)])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 1)
        #expect(record.studioState == .pending)
        #expect(record.studioFailure == nil)
        #expect(record.attempt?.id == studio.requests.first?.attempt)
    }
}

struct SaveFailed: Error {}

/// A renderer that calls `watch` with the request before it draws.
struct WatchingStudio: StudioRendering {
    let inner: FakeStudio
    let watch: @Sendable (StudioRequest) async -> Void

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        await watch(request)
        return try await inner.render(request)
    }

    func received(attempt: String) async {
        await inner.received(attempt: attempt)
    }
}
