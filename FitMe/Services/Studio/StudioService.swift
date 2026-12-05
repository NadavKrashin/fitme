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
}

/// Redraws a photo of one piece as a studio product photo: Google's image model behind FitMe's proxy.
protocol StudioRendering: Sendable {
    /// The studio photo as drawn (JPEG or PNG), not yet cut out or checked.
    func render(_ request: StudioRequest) async throws -> Data
}

enum StudioPhotoError: Error, Equatable {
    /// The user hasn't allowed sending photos to Google (see `AIConsent`).
    case consentNeeded
    /// The proxy answered without an image.
    case noImage
    /// Nothing could be cut out of what was drawn.
    case noPiece
    /// What was drawn isn't the same piece: its colors changed (`StudioFidelity`).
    case colorsChanged(String)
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

    private struct Body: Encodable {
        let image: String
        let background: String
        let category: String?
        let name: String?
        let neckline: String?
    }

    private struct Reply: Decodable {
        let image: String
    }

    /// Longest name the proxy takes: tagging's names are a few words.
    private static let longestName = 60

    func render(_ request: StudioRequest) async throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(Body(
            image: request.sourceJPEG.base64EncodedString(),
            background: request.background.rawValue,
            category: request.category?.rawValue,
            name: request.name.flatMap(Self.sendableName),
            neckline: request.neckline?.rawValue
        ))
        let consent = consent
        let stillWanted = request.stillWanted
        let signed = SignedRequest(access: access, transport: transport) {
            guard await stillWanted() else { throw StudioPhotoError.notWanted }
            // Last, with nothing to wait on between it and the send: asking about the piece can wait (on the main
            // actor), and permission withdrawn meanwhile must still stop the photo.
            guard consent.studioMaySend else { throw StudioPhotoError.consentNeeded }
        }
        let reply = try await signed.post(body, to: endpoint, feature: "studio", timeout: 90)
        guard let image = (try? JSONDecoder().decode(Reply.self, from: reply))
            .flatMap({ Data(base64Encoded: $0.image) }),
            !image.isEmpty
        else {
            Logger.studio.error("Studio reply unreadable: \(reply.count, privacy: .public) bytes")
            throw StudioPhotoError.noImage
        }
        return image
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

    func render(_ request: StudioRequest) async throws -> Data {
        guard consent.studioMaySend else { throw StudioPhotoError.consentNeeded }
        return try await inner.render(request)
    }
}
