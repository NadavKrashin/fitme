import FitEngine
import Foundation

/// One try at a studio photo, as the proxy knows it: the UUID sent as `attempt`, and the inputs the first ask sent.
/// The proxy draws an attempt once and refuses it with other inputs, so asking again sends these, never what the piece
/// says now (the owner can rename it, or its colors change the background, while it's being drawn).
struct StudioAttempt: Codable, Equatable {
    let id: String
    /// `StudioBackground`'s raw value.
    let background: String
    /// `ItemCategory`'s raw value.
    let category: String?
    /// As sent: after `ProxyStudio.sendableName`.
    let name: String?
    /// `Neckline`'s raw value.
    let neckline: String?

    /// A new attempt for what the request asks.
    init(for request: StudioRequest) {
        id = UUID().uuidString
        background = request.background.rawValue
        category = request.category?.rawValue
        name = request.name.flatMap(ProxyStudio.sendableName)
        neckline = request.neckline?.rawValue
    }

    /// The same inputs under a new id: the one replacement made when the proxy says the attempt is gone.
    func replaced() -> StudioAttempt {
        StudioAttempt(id: UUID().uuidString, background: background, category: category, name: name, neckline: neckline)
    }

    private init(id: String, background: String, category: String?, name: String?, neckline: String?) {
        self.id = id
        self.background = background
        self.category = category
        self.name = name
        self.neckline = neckline
    }

    /// The request this attempt asks for, from `source`; nil when this build can't read one of its inputs.
    func request(
        from source: Data,
        stillWanted: @escaping @Sendable () async -> Bool
    ) -> StudioRequest? {
        guard let background = StudioBackground(rawValue: background) else { return nil }
        let category = category.map(ItemCategory.init(rawValue:))
        let neckline = neckline.map(Neckline.init(rawValue:))
        // An input this build doesn't know: the request can't be told apart from the first ask's, so it isn't made.
        if category == .some(nil) || neckline == .some(nil) {
            return nil
        }
        return StudioRequest(
            sourceJPEG: source,
            background: background,
            category: category.flatMap(\.self),
            name: name,
            neckline: neckline.flatMap(\.self),
            stillWanted: stillWanted,
            attempt: id
        )
    }
}

extension StudioPhotoHolding {
    /// The try in flight, or the one kept after it failed with no answer (`StudioPhotoMaker`). Stored as JSON text, so
    /// one a later build wrote that this one can't read is nil.
    var attempt: StudioAttempt? {
        get { studioAttempt.flatMap { try? JSONDecoder().decode(StudioAttempt.self, from: Data($0.utf8)) } }
        set {
            let json = newValue.flatMap { try? JSONEncoder().encode($0) }
            studioAttempt = json.flatMap { String(bytes: $0, encoding: .utf8) }
        }
    }
}
