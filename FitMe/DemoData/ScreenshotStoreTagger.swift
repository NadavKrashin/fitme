#if STAGING
import FitEngine
import Foundation

/// "Before you buy" for screenshots and trying it in the Simulator: canned readings instead of Claude, so a library
/// photo can be checked with no network. The colors still come from the photo, so each reading is meant for a photo
/// of that color (the demo closet's own photos do):
///
/// 1. burgundy chinos: a piece the closet lacks (the burgundy sweater's photo),
/// 2. white leather sneakers: a copy of an owned pair (the white sneakers' photo),
/// 3. a brown leather bag: an extra (the messenger bag's photo),
/// 4. an answer that can't be read, to try filling in the details by hand,
///
/// then round again.
actor ScreenshotStoreTagger: TaggingService {
    private var calls = 0

    private static let readings: [ItemTags?] = [
        ItemTags(
            name: "Burgundy chinos", category: .bottom, subcategory: "chinos", pattern: .solid, formality: 3,
            warmth: 2, fit: .regular, isStatement: false, styleTags: [.classic], waterResistant: false,
            fabric: .cotton, metal: nil
        ),
        ItemTags(
            name: "White leather sneakers", category: .shoes, subcategory: "sneakers", pattern: .solid, formality: 2,
            warmth: 2, fit: .regular, isStatement: false, styleTags: [.minimal], waterResistant: false,
            fabric: .leather, metal: nil
        ),
        ItemTags(
            name: "Brown leather bag", category: .bag, subcategory: "messenger bag", pattern: .solid, formality: 3,
            warmth: 1, fit: .regular, isStatement: false, styleTags: [.classic], waterResistant: false,
            fabric: .leather, metal: nil
        ),
        nil,
    ]

    func tag(jpeg _: Data, listing _: String?) async throws -> TaggedPhoto {
        defer { calls += 1 }
        guard let tags = Self.readings[calls % Self.readings.count] else { throw ClaudeError.invalidResponse }
        return TaggedPhoto(tags: tags, itemBox: nil)
    }
}
#endif
