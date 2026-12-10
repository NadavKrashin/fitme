import FitEngine
import Foundation
import os

/// What a studio photo is drawn from.
struct StudioRequest: Sendable {
    /// The piece cut out on `background`, or the photo cropped around it (JPEG).
    let sourceJPEG: Data
    let background: StudioBackground
    /// From tagging, when the piece was tagged.
    let category: ItemCategory?
    /// What the owner calls it, from tagging ("Cream shearling aviator jacket").
    let name: String?
    /// From tagging, when it read one: sent as the proxy's own word for it, so the redraw keeps the neckline.
    var neckline: Neckline?
    /// Whether the piece still wants this drawing, asked right before each send: its draft may have been discarded or
    /// given another photo while the request was being signed.
    var stillWanted: @Sendable () async -> Bool = { true }
    /// The app's `StudioAttempt` id, sent so a drawing the phone didn't receive can be asked for again for free. Nil
    /// sends none (the ingestion runner).
    var attempt: String?
}

/// What Claude, asked by the proxy, said of a drawing next to the photo it was drawn from.
enum StudioVerdict: Sendable, Equatable {
    case same
    /// A different piece, with the proxy's codes for what differs ("color", "pockets").
    case different([String])
    /// There's no verdict to go by: the judge failed, timed out or answered out of shape.
    case unavailable

    /// The proxy's codes. Anything else from the network is dropped before it's logged.
    static let problemCodes: Set<String> = [
        "color", "pattern", "neckline", "collar", "closure", "pockets", "sleeves", "length", "count",
        "added_detail", "dropped_detail", "different_item", "insufficient_evidence",
    ]
}

/// A studio photo as drawn (JPEG or PNG), not yet cut out, with the judge's verdict on it.
struct StudioDrawing: Sendable {
    let image: Data
    let verdict: StudioVerdict

    /// The image, when the judge said it shows the same piece. Checked before anything is cut out, so a rejected
    /// drawing never reaches the closet; without a verdict it's rejected too, and the phone's version stays.
    func accepted() throws -> Data {
        switch verdict {
        case .same: image
        case let .different(problems): throw StudioPhotoError.judgedDifferent(problems)
        case .unavailable: throw StudioPhotoError.judgeUnavailable
        }
    }
}

/// Redraws a photo of one piece as a studio product photo: Google's image model behind FitMe's proxy, which also has
/// Claude judge the drawing.
protocol StudioRendering: Sendable {
    func render(_ request: StudioRequest) async throws -> StudioDrawing
    /// Tells the proxy the phone has dealt with the attempt's reply, so it doesn't hold the drawing. Best effort.
    func received(attempt: String) async
}

extension StudioRendering {
    func received(attempt _: String) async {}
}

enum StudioPhotoError: Error, Equatable {
    /// The user hasn't allowed sending photos to Google (see `AIConsent`).
    case consentNeeded
    /// The proxy answered without an image.
    case noImage
    /// Nothing could be cut out of what was drawn.
    case noPiece
    /// The judge said the drawing isn't the same piece, with its codes for what differs.
    case judgedDifferent([String])
    /// The judge gave no verdict (failed, timed out, or answered out of shape): the drawing isn't used.
    case judgeUnavailable
    /// The piece's photo was discarded or replaced before it was sent; nothing was.
    case notWanted
    /// It was drawn on another background than the one asked for, or on no plain one: cutting it out would take parts
    /// of the piece with the background.
    case backgroundChanged
}

/// FitMe's proxy (`POST /v1/studio`), signed like Claude's requests (`ProxyAccess`). The proxy holds the prompt and
/// Google's key; the app sends the photo, the background and what the piece is. The owner's permission, and whether the
/// piece still wants the drawing, are checked right before each send, after signing (which can wait on App Attest), not
/// only when the drawing is asked for.
struct ProxyStudio: StudioRendering {
    let endpoint: URL
    let access: any ClaudeAccess
    let transport: any HTTPTransport
    let consent: any AIConsentStoring
    /// Waits while the app is in the background: nothing is first sent there, where iOS may suspend the app after the
    /// proxy has counted the photo. The app passes `AppActivity.untilForeground`; the ingestion runner has no
    /// background.
    var untilForeground: @Sendable () async -> Void = {}

    private struct Body: Encodable {
        let image: String
        let background: String
        let category: String?
        let name: String?
        let neckline: String?
        /// Asks the proxy to have Claude judge the drawing; proxies from before the judge refuse it. Always true, so
        /// it's the same on every ask for one attempt (the proxy compares it).
        let check: Bool
        /// Left out when nil.
        let attempt: String?
    }

    /// The receipt's body: the attempt alone, or the proxy refuses it.
    private struct Receipt: Encodable {
        let attempt: String
    }

    private struct Reply: Decodable {
        let image: String
        /// Nil when the judge was unavailable.
        let verdict: ReplyVerdict?
    }

    private struct ReplyVerdict: Decodable {
        let same: Bool
        let problems: [String]
    }

    /// Longest name the proxy takes: tagging's names are a few words.
    private static let longestName = 60

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(Body(
            image: request.sourceJPEG.base64EncodedString(),
            background: request.background.rawValue,
            category: request.category?.rawValue,
            name: request.name.flatMap(Self.sendableName),
            neckline: request.neckline?.rawValue,
            check: true,
            attempt: request.attempt
        ))
        let consent = consent
        let stillWanted = request.stillWanted
        let untilForeground = untilForeground
        let signed = SignedRequest(access: access, transport: transport) {
            // First: the piece and permission are asked after the wait, which can be long.
            await untilForeground()
            // The wait also ends when the request is called off; then nothing is sent.
            try Task.checkCancellation()
            guard await stillWanted() else { throw StudioPhotoError.notWanted }
            // Last, with nothing to wait on between it and the send: asking about the piece can wait (on the main
            // actor), and permission withdrawn meanwhile must still stop the photo.
            guard consent.studioMaySend else { throw StudioPhotoError.consentNeeded }
        }
        let reply = try await signed.post(body, to: endpoint, feature: "studio", timeout: 90)
        guard let decoded = try? JSONDecoder().decode(Reply.self, from: reply),
              let image = Data(base64Encoded: decoded.image), !image.isEmpty
        else {
            Logger.studio.error("Studio reply unreadable: \(reply.count, privacy: .public) bytes")
            throw StudioPhotoError.noImage
        }
        return StudioDrawing(image: image, verdict: Self.verdict(decoded.verdict))
    }

    /// Tells the proxy the phone has dealt with the attempt's reply (`POST /v1/studio/received`), so it throws the
    /// drawing away instead of holding it. Signed like every request; it costs nothing, so it doesn't wait for the
    /// foreground. Best effort: once, briefly, a failure only logged (the proxy then keeps the drawing a while).
    func received(attempt: String) async {
        do {
            let body = try JSONEncoder().encode(Receipt(attempt: attempt))
            let receipt = endpoint.appending(path: "received")
            _ = try await SignedRequest(access: access, transport: transport)
                .post(body, to: receipt, feature: "studio", timeout: 10)
        } catch {
            // Only the kind of failure: never what the proxy said.
            let why = switch error {
            case let ClaudeError.api(status, _, _): "the proxy answered \(status)"
            case let error as URLError: "couldn't reach the proxy (\(error.code.rawValue))"
            default: "\(type(of: error))"
            }
            Logger.studio.notice("The proxy wasn't told a studio photo arrived: \(why, privacy: .public)")
        }
    }

    private static func verdict(_ verdict: ReplyVerdict?) -> StudioVerdict {
        guard let verdict else { return .unavailable }
        return verdict.same ? .same : .different(verdict.problems.filter(StudioVerdict.problemCodes.contains))
    }

    /// The name as the proxy accepts it, or nil to leave it out rather than have the whole request refused. The proxy
    /// allows letters and numbers as single code points (`\p{L}`, `\p{N}`) and ` .,'&()/-`, at most 60: so the name is
    /// composed first (a decomposed "é" becomes one letter), and a mark that stays on its own fails it.
    static func sendableName(_ name: String) -> String? {
        let composed = name.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let punctuation = Set(" .,'&()/-".unicodeScalars)
        let isAllowed = { (scalar: Unicode.Scalar) -> Bool in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                true
            default:
                punctuation.contains(scalar)
            }
        }
        let scalars = composed.unicodeScalars
        guard !scalars.isEmpty, scalars.count <= longestName, scalars.allSatisfy(isAllowed) else { return nil }
        return composed
    }
}

/// Lets a studio photo be asked for only once the user has allowed sending photos to Google: the gate for the canned
/// staging service, which sends nothing. `ProxyStudio` checks again right before it sends.
struct ConsentGatedStudio: StudioRendering {
    let inner: any StudioRendering
    let consent: any AIConsentStoring

    func render(_ request: StudioRequest) async throws -> StudioDrawing {
        guard consent.studioMaySend else { throw StudioPhotoError.consentNeeded }
        return try await inner.render(request)
    }

    func received(attempt: String) async {
        await inner.received(attempt: attempt)
    }
}
