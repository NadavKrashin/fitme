import Foundation
import Testing
@testable import FitMe

struct ClaudeClientTests {
    private func client(_ transport: RecordingTransport, key: String? = "sk-test") -> ClaudeClient {
        ClaudeClient(access: OwnKeyAccess(apiKey: { key }), transport: transport)
    }

    private func call(_ client: ClaudeClient) async throws -> String {
        try await client.structuredOutput(StructuredRequest(
            feature: .tag,
            model: "claude-opus-5-5",
            effort: "low",
            system: "Describe it.",
            content: [.jpeg(Data([0xFF, 0xD8])), .text("Tag this item.")],
            schema: .object(["type": .string("object")])
        ))
    }

    @Test func sendsTheDocumentedRequestShape() async throws {
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        _ = try await call(client(transport))

        let request = try #require(await transport.requests.first)
        #expect(request.url == OwnKeyAccess.anthropicEndpoint)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-test")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == OwnKeyAccess.apiVersion)
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == OwnKeyAccess.fallbackBeta)
        #expect(request.value(forHTTPHeaderField: "x-fitme-feature") == "tag")

        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "claude-opus-5-5")
        #expect(json["max_tokens"] as? Int == 16000)
        #expect(json["fallbacks"] as? String == "default")
        let outputConfig = try #require(json["output_config"] as? [String: Any])
        #expect(outputConfig["effort"] as? String == "low")
        #expect((outputConfig["format"] as? [String: Any])?["type"] as? String == "json_schema")

        let message = try #require((json["messages"] as? [[String: Any]])?.first)
        #expect(message["role"] as? String == "user")
        let blocks = try #require(message["content"] as? [[String: Any]])
        #expect(blocks.map { $0["type"] as? String } == ["image", "text"])
        let source = try #require(blocks[0]["source"] as? [String: Any])
        #expect(source["type"] as? String == "base64")
        #expect(source["media_type"] as? String == "image/jpeg")
        #expect(source["data"] as? String == "/9g=")
    }

    /// Tagging, the stylist and the bag check send one turn, byte for byte as before earlier turns could be sent:
    /// the same bytes keep the API's compiled-schema cache warm and the proxy's checks unchanged.
    @Test func aSingleTurnRequestIsSentExactlyAsBefore() async throws {
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        _ = try await call(client(transport))

        let body = try #require(await transport.requests.first?.httpBody)
        let expected = #"{"fallbacks":"default","max_tokens":16000,"messages":[{"content":[{"source":{"data":"\/9g=","#
            + #""media_type":"image\/jpeg","type":"base64"},"type":"image"},{"text":"Tag this item.","type":"text"}],"#
            + #""role":"user"}],"model":"claude-opus-5-5","output_config":{"effort":"low","format":{"schema":"#
            + #"{"type":"object"},"type":"json_schema"}},"system":"Describe it."}"#
        #expect(String(data: body, encoding: .utf8) == expected)
    }

    /// A turn cancelled while the request is being authorized (App Attest registering takes a second or two) is
    /// never posted: a deleted chat message, photo and all, isn't sent and uses no allowance.
    @Test func aCancelledRequestIsNotPosted() async throws {
        let access = GatedAccess()
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        let client = ClaudeClient(access: access, transport: transport)
        let request = Task { try await call(client) }
        await access.reached()

        request.cancel()
        access.open()

        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(await transport.requests.isEmpty)
    }

    @Test func returnsTheTextBlockAndIgnoresThinking() async throws {
        let transport = RecordingTransport(body: messagesResponse(text: #"{"name":"Tee"}"#))
        #expect(try await call(client(transport)) == #"{"name":"Tee"}"#)
    }

    @Test func refusalIsAnError() async {
        let body = #"{"content":[],"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber"}}"#
        await #expect(throws: ClaudeError.refusal(category: "cyber")) {
            try await call(client(RecordingTransport(body: body)))
        }
    }

    @Test func truncatedOutputIsAnError() async {
        let transport = RecordingTransport(body: messagesResponse(text: "{\"na", stopReason: "max_tokens"))
        await #expect(throws: ClaudeError.truncated) { try await call(client(transport)) }
    }

    @Test func apiErrorsCarryStatusAndType() async {
        let body = #"{"type":"error","error":{"type":"rate_limit_error","message":"Slow down"},"request_id":"req_1"}"#
        let error = await #expect(throws: ClaudeError.self) {
            try await call(client(RecordingTransport(status: 429, body: body)))
        }
        #expect(error == .api(status: 429, type: "rate_limit_error", message: "Slow down"))
        #expect(error?.isRetryable == true)
        #expect(ClaudeError.api(status: 400, type: "invalid_request_error", message: nil).isRetryable == false)
        #expect(ClaudeError.api(status: 529, type: "overloaded_error", message: nil).isRetryable == true)
    }

    @Test func missingKeyFailsWithoutSending() async {
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        await #expect(throws: ClaudeError.missingAPIKey) { try await call(client(transport, key: nil)) }
        #expect(await transport.requests.isEmpty)
    }

    /// The proxy's limits are final for now: no point retrying until the month (or the day) turns.
    @Test func proxyLimitsExplainThemselvesAndArentRetried() {
        let allowance = ClaudeError.api(status: 429, type: "allowance_exceeded", message: nil)
        #expect(!allowance.isRetryable)
        #expect(allowance.userMessage.contains("allowance"))
        #expect(!ClaudeError.api(status: 503, type: "daily_cap", message: nil).isRetryable)
        #expect(ClaudeError.api(status: 503, type: "ai_paused", message: nil).userMessage.contains("paused"))
    }

    @Test func aBuildWithoutAWayToClaudeSaysSo() async {
        let transport = RecordingTransport(body: messagesResponse(text: "{}"))
        let client = ClaudeClient(access: UnavailableAccess(), transport: transport)
        await #expect(throws: ClaudeError.unavailable) { try await call(client) }
        #expect(await transport.requests.isEmpty)
    }
}

/// Authorizes with a key, after waiting at a gate: a request held while it would be signed.
private final class GatedAccess: ClaudeAccess, Sendable {
    private let arrived = AsyncStream<Void>.makeStream()
    private let gate = AsyncStream<Void>.makeStream()

    var endpoint: URL {
        OwnKeyAccess.anthropicEndpoint
    }

    /// Returns once a request is waiting for its headers.
    func reached() async {
        for await _ in arrived.stream {
            return
        }
    }

    func open() {
        gate.continuation.finish()
    }

    func headers(for _: Data) async throws -> [String: String] {
        arrived.continuation.yield()
        for await _ in gate.stream {}
        return ["x-api-key": "sk-test"]
    }

    func forgetDevice(rejected _: [String: String]) async -> Bool {
        false
    }
}
