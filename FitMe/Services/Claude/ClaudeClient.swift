import Foundation
import os

/// Sends HTTP requests. `URLSession` in the app; a recorder in tests.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

enum ClaudeError: Error, Equatable {
    case missingAPIKey
    /// This build has no way to reach Claude (a production build without a proxy configured).
    case unavailable
    /// The user hasn't allowed sending data to Claude (see `AIConsent`).
    case consentNeeded
    /// Non-2xx response. `type` is the API's error type, e.g. `rate_limit_error`.
    case api(status: Int, type: String?, message: String?)
    case refusal(category: String?)
    case truncated
    case noTextOutput
    case invalidResponse

    /// The proxy's answers that waiting a moment won't change: the month's allowance, a pause, today's cap, an
    /// install it can't verify.
    static let proxyLimits: Set<String> = [
        "allowance_exceeded", "ai_paused", "daily_cap", "attestation_failed", "attestation_required",
    ]

    /// 429, 5xx and 529 (overloaded) are worth retrying later; everything else needs a change first.
    var isRetryable: Bool {
        guard case let .api(status, type, _) = self, !Self.proxyLimits.contains(type ?? "") else { return false }
        return status == 429 || status >= 500
    }

    var userMessage: String {
        switch self {
        case .missingAPIKey:
            "Add your Claude API key in Settings to use Claude."
        case .unavailable:
            "Claude isn't set up in this version of FitMe. You can still tag by hand."
        case .consentNeeded:
            "Claude is off. Turn it on in Settings, or tag by hand."
        case .api(_, "allowance_exceeded"?, _):
            "You've used this month's AI allowance. It resets on the 1st; you can still tag by hand."
        case .api(_, "ai_paused"?, _):
            "FitMe's AI features are paused for now. You can still tag by hand."
        case .api(_, "daily_cap"?, _):
            "FitMe's AI is at capacity for today. Try again tomorrow, or tag by hand."
        case .api(_, "attestation_failed"?, _), .api(_, "attestation_required"?, _):
            "This copy of FitMe couldn't be verified, so Claude isn't available on it."
        case let .api(status, _, _) where status == 401:
            "Claude rejected the API key. Check it in Settings."
        case .api where isRetryable:
            "Claude is busy right now. Try again in a moment."
        case let .api(_, _, message):
            "Claude couldn't process this photo\(message.map { ": \($0)" } ?? ".")"
        case .refusal:
            "Claude declined to describe this photo. Tag it by hand."
        case .truncated, .noTextOutput, .invalidResponse:
            // Shown by tagging, the stylist and the bag check alike, so it names no next step of one of them.
            "Claude's answer couldn't be read. Try again."
        }
    }
}

/// One structured-output request: the user's turn for one feature, answered as JSON matching `schema`.
struct StructuredRequest {
    let feature: ClaudeFeature
    let model: String
    let effort: String
    let system: String
    /// The user's turn being answered.
    let content: [ContentBlock]
    let schema: JSONValue
    var maxTokens = 16000
    /// Earlier turns of a conversation, oldest first, from the user's and alternating, so that `content` follows an
    /// assistant turn. Empty for the features that ask once.
    var history: [MessagesRequest.Message] = []
}

/// Minimal Messages API client: one request, one response, structured JSON output. Where requests go, and how
/// they're authorized, is `access`: FitMe's proxy, or the user's own key.
///
/// Swift has no official Anthropic SDK, so this speaks the documented HTTP API directly.
struct ClaudeClient: Sendable {
    let access: any ClaudeAccess
    let transport: any HTTPTransport

    /// Sends the user's turn, after any earlier ones, and returns the model's JSON text output.
    func structuredOutput(_ ask: StructuredRequest) async throws -> String {
        let request = MessagesRequest(
            model: ask.model,
            maxTokens: ask.maxTokens,
            system: ask.system,
            messages: ask.history + [.init(role: .user, content: ask.content)],
            outputConfig: .init(effort: ask.effort, format: OutputFormat(type: "json_schema", schema: ask.schema)),
            fallbacks: "default"
        )
        let response = try await send(request, feature: ask.feature)

        switch response.stopReason {
        case "refusal": throw ClaudeError.refusal(category: response.stopDetails?.category)
        case "max_tokens": throw ClaudeError.truncated
        case "end_turn", nil: break
        case let reason?:
            // Read as usual; logged so an answer cut short another way (the context window) can be told apart. By
            // name only for the protocol's own values: the field is a string from the network.
            let known = ["stop_sequence", "tool_use", "pause_turn", "model_context_window_exceeded"]
            let name = known.contains(reason) ? reason : "unknown stop reason"
            Logger.claude.info(
                "Unusual stop reason \(name, privacy: .public) for \(ask.feature.rawValue, privacy: .public)"
            )
        }
        let text = response.content.compactMap(\.text).joined()
        guard !text.isEmpty else { throw ClaudeError.noTextOutput }
        return text
    }

    func send(_ body: MessagesRequest, feature: ClaudeFeature) async throws -> MessagesResponse {
        // Sorted keys keep the schema byte-identical across requests, so the API's compiled-schema cache hits.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(body)
        let headers = try await access.headers(for: data)
        // Authorizing can take a while (App Attest registering): a request cancelled meanwhile, such as a chat
        // message deleted with "New chat", is never posted.
        try Task.checkCancellation()
        do {
            return try await post(data, headers: headers, feature: feature)
        } catch let error as ClaudeError {
            switch error {
            case .api(409, "assertion_replayed"?, _):
                // Signed before a request that reached the proxy first, and fell out of its window: sign again.
                break
            case .api(401, "attestation_failed"?, _) where await access.forgetDevice(rejected: headers):
                // The proxy lost this device's key (or it was reset): attest again, once.
                break
            default:
                throw error
            }
            let signedAgain = try await access.headers(for: data)
            try Task.checkCancellation()
            return try await post(data, headers: signedAgain, feature: feature)
        }
    }

    private func post(
        _ body: Data,
        headers: [String: String],
        feature: ClaudeFeature
    ) async throws -> MessagesResponse {
        var request = URLRequest(url: access.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(feature.rawValue, forHTTPHeaderField: "x-fitme-feature")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = body

        let (data, response) = try await transport.send(request)
        try Self.check(data, response)
        do {
            return try JSONDecoder().decode(MessagesResponse.self, from: data)
        } catch {
            // Where the envelope broke, never what it said.
            let what = (error as? DecodingError)?.summary ?? "not decodable"
            Logger.claude.error("""
            Messages response unreadable: \(what, privacy: .public), \(data.count, privacy: .public) bytes, \
            feature \(feature.rawValue, privacy: .public)
            """)
            throw ClaudeError.invalidResponse
        }
    }

    /// Throws the API's (or the proxy's, which uses the same shape) error for a non-2xx response.
    static func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            Logger.claude.error("Response check: not an HTTP response")
            throw ClaudeError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let error = try? JSONDecoder().decode(APIErrorBody.self, from: data)
            throw ClaudeError.api(status: http.statusCode, type: error?.error.type, message: error?.error.message)
        }
    }
}

// MARK: - Wire types

struct MessagesRequest: Encodable {
    struct Message: Encodable {
        let role: MessageRole
        let content: [ContentBlock]
    }

    struct OutputConfig: Encodable {
        let effort: String
        let format: OutputFormat
    }

    let model: String
    let maxTokens: Int
    let system: String
    let messages: [Message]
    let outputConfig: OutputConfig
    let fallbacks: String

    private enum CodingKeys: String, CodingKey {
        case model, system, messages, fallbacks
        case maxTokens = "max_tokens"
        case outputConfig = "output_config"
    }
}

enum MessageRole: String, Encodable {
    case user, assistant
}

/// A content block: an image (the user's turns only) or text.
enum ContentBlock: Encodable {
    case jpeg(Data)
    case text(String)

    private enum CodingKeys: String, CodingKey { case type, source, text }
    private enum SourceKeys: String, CodingKey { case type, mediaType = "media_type", data }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .jpeg(data):
            try container.encode("image", forKey: .type)
            var source = container.nestedContainer(keyedBy: SourceKeys.self, forKey: .source)
            try source.encode("base64", forKey: .type)
            try source.encode("image/jpeg", forKey: .mediaType)
            try source.encode(data.base64EncodedString(), forKey: .data)
        case let .text(text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        }
    }
}

struct OutputFormat: Encodable {
    let type: String
    let schema: JSONValue
}

struct MessagesResponse: Decodable {
    struct Block: Decodable {
        let type: String
        /// Set on `text` blocks; thinking and fallback blocks are ignored.
        let text: String?
    }

    struct StopDetails: Decodable {
        let category: String?
    }

    let content: [Block]
    let stopReason: String?
    let stopDetails: StopDetails?

    private enum CodingKeys: String, CodingKey {
        case content
        case stopReason = "stop_reason"
        case stopDetails = "stop_details"
    }
}

private struct APIErrorBody: Decodable {
    struct Detail: Decodable {
        let type: String
        let message: String
    }

    let error: Detail
}

/// Arbitrary JSON, for schemas built in code.
indirect enum JSONValue: Encodable, Equatable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}
