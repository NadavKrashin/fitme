import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// The neckline tagging read is kept with the photo the studio photo is drawn from, and goes with every drawing of
/// that photo: the first, a retry, and after Undo. A new photo, such as the shop's, clears it.
@MainActor
struct StudioNecklineTests {
    let container = try! Persistence.makeInMemoryContainer()

    private func model(studio: FakeStudio) -> CaptureModel {
        CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(neckline: .boat),
            studio: studio,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: "product-image"),
            context: container.mainContext
        )
    }

    private func importedRecord(_ capture: CaptureModel) async throws -> ItemRecord {
        await capture.importPhotos(loaders([Data([1])]))
        let draft = try #require(try container.mainContext.fetch(FetchDescriptor<CaptureDraft>()).first)
        #expect(draft.neckline == .boat)
        capture.confirm(draft, as: draft.proposedItem)
        return try #require(try container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first)
    }

    @Test func theNecklineGoesWithTheFirstDrawingAndARetry() async throws {
        let studio = FakeStudio(error: .api(status: 502, type: "api_error", message: nil))
        let capture = model(studio: studio)
        let record = try await importedRecord(capture)
        #expect(record.neckline == .boat)

        studio.fail(with: nil)
        await capture.makeStudioPhoto(for: record)

        #expect(studio.requests.map(\.neckline) == [.boat, .boat])
        #expect(record.studioState == .done)
    }

    @Test func theShopsPhotoClearsItAndUndoBringsItBack() async throws {
        let capture = model(studio: FakeStudio())
        let record = try await importedRecord(capture)
        let page = try #require(ProductPage(snapshot: PageSnapshot(
            url: "https://shop.test/p/tee",
            title: "Tee",
            jsonLD: [#"{"@type":"Product","name":"Plain tee","image":"https://shop.test/p.jpg"}"#],
            meta: [:],
            images: []
        )))

        let change = try await capture.useProductPhoto(
            at: #require(URL(string: "https://shop.test/p.jpg")),
            from: page,
            for: record
        )
        #expect(record.neckline == nil)

        capture.restore(record, to: change.previous)
        #expect(record.neckline == .boat)
    }

    /// The proxy takes exactly these words (`necklineSentences` in server/claude-proxy/src/studio.ts) and refuses any
    /// other, so a neckline added on one side only would have every drawing of it refused.
    @Test func theSetIsTheOneTheProxyTakes() {
        #expect(Neckline.allCases.map(\.rawValue) == [
            "crew", "scoop", "boat", "vee", "square", "mock", "turtleneck", "shirtCollar", "lapel", "hood", "cowl",
            "offShoulder", "halter", "strapless", "none", "unknown",
        ])
    }
}
