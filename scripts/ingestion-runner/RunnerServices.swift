import FitEngine
import Foundation
import os

/// The app's own Claude and studio clients, pointed at the staging proxy the way the Simulator reaches it: no App
/// Attest, a stable install ID instead (only the staging proxy accepts that).
struct RunnerServices {
    /// Statically valid literal; cannot fail.
    static let stagingProxy = URL(string: "https://fitme-claude-proxy-staging.krashin23.workers.dev")!

    let tagger: ClaudeTaggingService
    let studio: ProxyStudio

    static func live() throws -> RunnerServices {
        let secrets = InMemorySecretStore()
        try secrets.write(installID(), for: .installID)
        let consent = RunnerConsent()
        let transport = URLSession.shared
        let access = ProxyAccess(base: stagingProxy, attest: NoAppAttest(), secrets: secrets, transport: transport)
        let client = ClaudeClient(access: ConsentGatedAccess(inner: access, consent: consent), transport: transport)
        return RunnerServices(
            tagger: ClaudeTaggingService(client: client),
            studio: ProxyStudio(
                endpoint: stagingProxy.appending(path: "v1/studio"),
                access: access,
                transport: transport,
                consent: consent
            )
        )
    }

    /// The runner's install ID, kept outside the checkout so every run counts against one staging allowance.
    private static func installID() throws -> String {
        let folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "FitMe Ingestion Runner")
        let file = folder.appending(path: "install-id")
        if let stored = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: stored) != nil {
            return stored
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        try id.write(to: file, atomically: true, encoding: .utf8)
        return id
    }
}

/// A Mac has no App Attest for a command-line tool: requests carry the install ID, as from the Simulator.
struct NoAppAttest: AppAttesting {
    var isSupported: Bool {
        false
    }

    func generateKey() async throws -> String {
        throw RunnerError.missing("App Attest")
    }

    func attestKey(_: String, clientDataHash _: Data) async throws -> Data {
        throw RunnerError.missing("App Attest")
    }

    func generateAssertion(_: String, clientDataHash _: Data) async throws -> Data {
        throw RunnerError.missing("App Attest")
    }
}

/// Running the runner with `--live` is the owner's yes to Claude and to studio photos.
struct RunnerConsent: AIConsentStoring {
    func read() -> AIConsent {
        .allowed
    }

    func write(_: AIConsent) {}

    func readChat() -> AIConsent {
        .declined
    }

    func writeChat(_: AIConsent) {}

    func readStudio() -> AIConsent {
        .allowed
    }

    func writeStudio(_: AIConsent) {}
}

/// Tagging's whole answer, kept so a replay can crop to the same box: `TaggedReading` drops the box and the turn.
struct SavedTagging: Codable {
    let tags: ItemTags
    let itemBox: ItemBox?
    let turn: QuarterTurn
    let neckline: Neckline

    init(_ tagged: TaggedPhoto) {
        tags = tagged.tags
        itemBox = tagged.itemBox
        turn = tagged.turn
        neckline = tagged.neckline
    }

    var tagged: TaggedPhoto {
        TaggedPhoto(tags: tags, itemBox: itemBox, turn: turn, neckline: neckline)
    }
}

/// Passes each photo to `inner` and keeps its answer, so the app's own `TaggingService.read` crops with it.
final class RecordingTagger: TaggingService {
    private let inner: any TaggingService
    private let answers = OSAllocatedUnfairLock<TaggedPhoto?>(initialState: nil)

    init(_ inner: any TaggingService) {
        self.inner = inner
    }

    var answer: TaggedPhoto? {
        answers.withLock { $0 }
    }

    func tag(jpeg: Data, listing: String?) async throws -> TaggedPhoto {
        let tagged = try await inner.tag(jpeg: jpeg, listing: listing)
        answers.withLock { $0 = tagged }
        return tagged
    }
}

/// An earlier run's answer, given again without asking Claude.
struct SavedTagger: TaggingService {
    let saved: SavedTagging

    func tag(jpeg _: Data, listing _: String?) async throws -> TaggedPhoto {
        saved.tagged
    }
}
