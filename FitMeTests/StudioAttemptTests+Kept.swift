import FitEngine
import Foundation
import Testing
@testable import FitMe

/// When the proxy's answer says nothing about the drawing, or nothing may be sent: the attempt is kept, so a later
/// ask gets the drawing the proxy may already have made instead of a second, counted one.
extension StudioAttemptTests {
    /// The gateway in front of the proxy, not the proxy: an HTML page, so no type.
    nonisolated static let gateway = ClaudeError.api(status: 502, type: nil, message: nil)

    @Test func anUntypedGatewayErrorIsAskedAgainWithTheSameAttempt() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([Self.gateway])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 2)
        #expect(Set(studio.requests.map(\.attempt)).count == 1)
        #expect(record.studioState == .done)
    }

    @Test func anUntypedGatewayErrorTwiceFailsKeepingTheAttempt() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([Self.gateway, ClaudeError.api(status: 504, type: nil, message: nil)])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 2)
        #expect(record.studioFailureKind == .unavailable)
        #expect(try onDisk().attempt?.id == studio.requests.first?.attempt)
    }

    /// The proxy's own 502 after Google failed: it gave the use back, and has no drawing for the attempt.
    @Test func theProxysOwnErrorClearsTheAttemptAndIsntAskedAgain() async throws {
        let record = try record()
        let studio = FakeStudio()
        studio.answer([ClaudeError.api(status: 502, type: "api_error", message: "Couldn't make the studio photo.")])

        await capture(studio).makeStudioPhoto(for: record)

        #expect(studio.requests.count == 1)
        #expect(record.studioState == .failed)
        #expect(try onDisk().studioAttempt == nil)
    }

    @Test func aLaunchWithoutPermissionKeepsTheAttemptForALaterTap() async throws {
        let first = Self.firstAsk()
        let record = try record(pending: first)
        let studio = FakeStudio()
        let consent = ConsentBox(.allowed, studio: .declined)

        let capture = capture(studio, consent: consent)
        await capture.resumePending()

        #expect(studio.requests.isEmpty)
        #expect(record.studioFailureKind == .interrupted)
        #expect(try onDisk().attempt == first)

        consent.studio = .allowed
        await capture.makeStudioPhoto(for: record)

        #expect(studio.requests.map(\.attempt) == [first.id])
        #expect(record.studioState == .done)
    }

    /// An attempt a later build wrote: it can't be asked for as it was, so the piece gets one new, marked try.
    @Test func aPendingPieceWithAnUnreadableAttemptGetsOneMarkedNewTry() async throws {
        let record = try record(isPending: true)
        record.studioAttempt = "not an attempt this build can read"
        try container.mainContext.save()
        let studio = FakeStudio()

        await capture(studio).resumePending()

        #expect(studio.requests.count == 1)
        #expect(studio.requests.first?.attempt != nil)
        #expect(record.studioState == .done)
    }
}
