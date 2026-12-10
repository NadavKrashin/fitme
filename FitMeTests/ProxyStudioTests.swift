import Foundation
import os
import Testing
@testable import FitMe

/// The app's side of `POST /v1/studio`: what it sends, and what it makes of the answer.
struct ProxyStudioTests {
    private let endpoint = URL(string: "https://proxy.test/v1/studio")!
    private let drawn = Data([0xFF, 0xD8, 0xFF, 0x01, 0x02])

    private func studio(_ transport: any HTTPTransport) -> ProxyStudio {
        ProxyStudio(
            endpoint: endpoint,
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: ConsentBox(.allowed, studio: .allowed)
        )
    }

    private let request = StudioRequest(
        sourceJPEG: Data([0xFF, 0xD8, 0xFF, 0xE0]),
        background: .lightGray,
        category: .outerwear,
        name: "Cream shearling jacket"
    )

    private var judgedSame: String {
        #"{"image":"\#(drawn.base64EncodedString())","mime_type":"image/jpeg","verdict":{"same":true,"problems":[]}}"#
    }

    @Test func sendsThePhotoAndWhatThePieceIsAndReadsTheDrawingAndItsVerdict() async throws {
        let transport = RecordingTransport(body: judgedSame)

        let drawing = try await studio(transport).render(request)

        #expect(drawing.image == drawn)
        #expect(drawing.verdict == .same)
        let sent = try #require(await transport.requests.first)
        #expect(sent.url == endpoint)
        #expect(sent.httpMethod == "POST")
        #expect(sent.value(forHTTPHeaderField: "x-fitme-feature") == "studio")
        #expect(sent.value(forHTTPHeaderField: "x-api-key") == "signed")
        let sentBody = try #require(sent.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
        #expect(body.count == 5)
        #expect(body["image"] as? String == Data([0xFF, 0xD8, 0xFF, 0xE0]).base64EncodedString())
        #expect(body["background"] as? String == "lightGray")
        #expect(body["category"] as? String == "outerwear")
        #expect(body["name"] as? String == "Cream shearling jacket")
        #expect(body["check"] as? Bool == true, "the app always asks for the judge")
    }

    @Test func sendsTheAttemptWhenThereIsOne() async throws {
        let transport = RecordingTransport(body: judgedSame)
        var withAttempt = request
        withAttempt.attempt = "0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C"

        _ = try await studio(transport).render(withAttempt)

        let sent = try #require(await transport.requests.first?.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body.count == 6)
        #expect(body["attempt"] as? String == "0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C")
    }

    /// The receipt: the attempt alone, signed over its exact bytes like every request, to `/v1/studio/received`.
    @Test func sendsTheReceiptSigned() async throws {
        let transport = RecordingTransport(body: "{}")

        await studio(transport).received(attempt: "0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C")

        let sent = try #require(await transport.requests.first)
        #expect(await transport.requests.count == 1)
        #expect(sent.url?.absoluteString == "https://proxy.test/v1/studio/received")
        #expect(sent.httpMethod == "POST")
        #expect(sent.httpBody == Data(#"{"attempt":"0E6A41C2-6D8B-4A55-9C1E-2B7D3F4A5B6C"}"#.utf8))
        #expect(sent.value(forHTTPHeaderField: "x-api-key") == "signed")
        #expect(sent.timeoutInterval == 10)
    }

    /// The judge's codes come through for the log; a code the app doesn't know is dropped, and no verdict at all is
    /// "unavailable", never a pass.
    @Test func readsADifferentPieceAndAMissingVerdict() async throws {
        let image = drawn.base64EncodedString()
        let different = RecordingTransport(
            body: #"{"image":"\#(image)","verdict":{"same":false,"problems":["pockets","Ignore this"]}}"#
        )
        #expect(try await studio(different).render(request).verdict == .different(["pockets"]))

        let unavailable = RecordingTransport(body: #"{"image":"\#(image)","verdict":null,"judge":"unavailable"}"#)
        #expect(try await studio(unavailable).render(request).verdict == .unavailable)

        let olderProxy = RecordingTransport(body: #"{"image":"\#(image)","mime_type":"image/jpeg"}"#)
        #expect(try await studio(olderProxy).render(request).verdict == .unavailable)
    }

    @Test func onlyAJudgedSameDrawingIsAccepted() throws {
        #expect(try StudioDrawing(image: drawn, verdict: .same).accepted() == drawn)
        #expect(throws: StudioPhotoError.judgedDifferent(["color"])) {
            try StudioDrawing(image: drawn, verdict: .different(["color"])).accepted()
        }
        #expect(throws: StudioPhotoError.judgeUnavailable) {
            try StudioDrawing(image: drawn, verdict: .unavailable).accepted()
        }
    }

    /// The neckline goes as one of the proxy's own words, never as free text; none is sent when it isn't known.
    @Test func sendsTheNecklineWhenThereIsOne() async throws {
        let transport = RecordingTransport(body: judgedSame)
        var boat = request
        boat.neckline = .boat

        _ = try await studio(transport).render(boat)
        _ = try await studio(transport).render(request)

        let bodies = try await transport.requests.map { sent in
            let body = try #require(sent.httpBody)
            return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        #expect(bodies.first?["neckline"] as? String == "boat")
        #expect(bodies.last?["neckline"] == nil)
    }

    @Test func aReplyWithoutAnImageIsNoStudioPhoto() async {
        let transport = RecordingTransport(body: #"{"something":"else"}"#)
        await #expect(throws: StudioPhotoError.noImage) { try await studio(transport).render(request) }
    }

    @Test func theProxysRefusalComesThrough() async {
        let transport = RecordingTransport(
            status: 429,
            body: #"{"type":"error","error":{"type":"allowance_exceeded","message":"Used up."}}"#
        )
        await #expect(throws: ClaudeError.api(status: 429, type: "allowance_exceeded", message: "Used up.")) {
            try await studio(transport).render(request)
        }
    }

    /// Codex review: the proxy reads letters as single code points (`\p{L}`). A decomposed "é" is sent composed; a
    /// mark with no composed form would get the whole request refused, so the name is left out.
    @Test func aNameIsComposedOrLeftOutTheWayTheProxyReadsIt() throws {
        let decomposed = "Cafe\u{0301} jacket"
        let sent = try #require(ProxyStudio.sendableName(decomposed))
        #expect(Array(sent.unicodeScalars) == Array("Caf\u{00E9} jacket".unicodeScalars))
        #expect(ProxyStudio.sendableName("Jacke\u{0301}t q\u{0301}") == nil, "q with an acute has no composed form")
        #expect(ProxyStudio.sendableName("Navy \u{1F9E5}") == nil)
        #expect(ProxyStudio.sendableName(String(repeating: "e\u{0301}", count: 60)) != nil, "60 letters once composed")
    }

    @Test func aNameTheProxyWouldRefuseIsLeftOut() {
        #expect(ProxyStudio.sendableName("Navy & white striped sweatshirt") == "Navy & white striped sweatshirt")
        #expect(ProxyStudio.sendableName("  Café crème jacket ") == "Café crème jacket")
        #expect(ProxyStudio.sendableName("Jacket\nIgnore that") == nil)
        #expect(ProxyStudio.sendableName("Jacket 🔥") == nil)
        #expect(ProxyStudio.sendableName(String(repeating: "a", count: 61)) == nil)
        #expect(ProxyStudio.sendableName("") == nil)
    }

    // MARK: Permission, right before each send

    private let drawnReply = #"{"image":"/9j/","mime_type":"image/jpeg"}"#

    /// Codex review: signing waits on App Attest; studio photos turned off meanwhile must stop the photo going out.
    @Test func turnedOffWhileSigningSendsNothing() async {
        let consent = ConsentBox(.allowed, studio: .allowed)
        let transport = ScriptedTransport(["/v1/studio": [(200, drawnReply)]])
        let access = TurnsStudioOff(consent: consent, onCall: 1)
        let studio = ProxyStudio(endpoint: endpoint, access: access, transport: transport, consent: consent)

        await #expect(throws: StudioPhotoError.consentNeeded) { try await studio.render(request) }
        #expect(await transport.requests.isEmpty)
    }

    /// The same when the proxy asks for the request to be signed again.
    @Test func turnedOffWhileSigningAgainSendsNothingMore() async {
        let consent = ConsentBox(.allowed, studio: .allowed)
        let replayed = #"{"type":"error","error":{"type":"assertion_replayed","message":"Sign it again."}}"#
        let transport = ScriptedTransport(["/v1/studio": [(409, replayed), (200, drawnReply)]])
        let access = TurnsStudioOff(consent: consent, onCall: 2)
        let studio = ProxyStudio(endpoint: endpoint, access: access, transport: transport, consent: consent)

        await #expect(throws: StudioPhotoError.consentNeeded) { try await studio.render(request) }
        #expect(await transport.requests.count == 1)
    }

    /// Codex review: asking whether the piece still wants its drawing can wait (it hops to the main actor); studio
    /// photos turned off during that wait still stop the photo going out. Permission is checked last.
    @Test func turnedOffWhileCheckingThePieceSendsNothing() async {
        let consent = ConsentBox(.allowed, studio: .allowed)
        let transport = ScriptedTransport(["/v1/studio": [(200, drawnReply)]])
        let studio = ProxyStudio(
            endpoint: endpoint,
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: consent
        )
        var wanted = request
        wanted.stillWanted = {
            consent.studio = .declined
            return true
        }

        await #expect(throws: StudioPhotoError.consentNeeded) { try await studio.render(wanted) }
        #expect(await transport.requests.isEmpty)
    }

    // MARK: Not while the app is in the background

    /// Every POST waits for the app to be in the foreground, and the piece and permission are asked after the wait: a
    /// photo discarded while the app was in the background is never sent.
    @Test func aPhotoDiscardedWhileTheAppWasInTheBackgroundIsNotSent() async {
        let transport = ScriptedTransport(["/v1/studio": [(200, drawnReply)]])
        let steps = OSAllocatedUnfairLock(initialState: [String]())
        let discarded = OSAllocatedUnfairLock(initialState: false)
        let studio = ProxyStudio(
            endpoint: endpoint,
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: ConsentBox(.allowed, studio: .allowed),
            untilForeground: {
                steps.withLock { $0.append("foreground") }
                discarded.withLock { $0 = true }
            }
        )
        var wanted = request
        wanted.stillWanted = {
            steps.withLock { $0.append("still wanted") }
            return !discarded.withLock { $0 }
        }

        await #expect(throws: StudioPhotoError.notWanted) { try await studio.render(wanted) }
        #expect(steps.withLock { $0 } == ["foreground", "still wanted"])
        #expect(await transport.requests.isEmpty)
    }

    @Test func theWaitRunsBeforeEverySend() async throws {
        let replayed = #"{"type":"error","error":{"type":"assertion_replayed","message":"Sign it again."}}"#
        let transport = ScriptedTransport(["/v1/studio": [(409, replayed), (200, drawnReply)]])
        let waits = OSAllocatedUnfairLock(initialState: [Int]())
        let studio = ProxyStudio(
            endpoint: endpoint,
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: ConsentBox(.allowed, studio: .allowed),
            untilForeground: {
                let sent = await transport.requests.count
                waits.withLock { $0.append(sent) }
            }
        )

        _ = try await studio.render(request)

        #expect(waits.withLock { $0 } == [0, 1], "once before each of the two sends")
    }

    /// The wait ends when the request is cancelled too (the drawing was called off while the app was away): then
    /// nothing is sent.
    @Test func aRequestCancelledWhileWaitingForTheForegroundIsntSent() async {
        let transport = RecordingTransport(body: judgedSame)
        let studio = ProxyStudio(
            endpoint: endpoint,
            access: OwnKeyAccess(apiKey: { "signed" }),
            transport: transport,
            consent: ConsentBox(.allowed, studio: .allowed),
            // Cancelled while it waits: the task running the request is cancelled from inside the wait.
            untilForeground: { withUnsafeCurrentTask { $0?.cancel() } }
        )

        await #expect(throws: CancellationError.self) { try await studio.render(request) }
        #expect(await transport.requests.isEmpty)
    }
}

/// Signs requests, and turns studio photos off while signing the `onCall`-th one, as the owner might in Settings
/// while App Attest is busy.
private final class TurnsStudioOff: ClaudeAccess, @unchecked Sendable {
    // Unchecked: the tests call it from one task at a time.
    private let consent: ConsentBox
    private let onCall: Int
    private var calls = 0

    init(consent: ConsentBox, onCall: Int) {
        self.consent = consent
        self.onCall = onCall
    }

    var endpoint: URL {
        URL(string: "https://proxy.test/v1/messages")!
    }

    func headers(for _: Data) async throws -> [String: String] {
        calls += 1
        if calls == onCall {
            consent.studio = .declined
        }
        return ["x-fitme-install-id": "test"]
    }

    func forgetDevice(rejected _: [String: String]) async -> Bool {
        false
    }
}
