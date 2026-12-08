import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// What's being written and attached: kept until the message is stored, and dropped with the conversation.
@MainActor
struct ChatDraftTests {
    let container = try! Persistence.makeInMemoryContainer()

    private func model(
        _ stylist: HeldStylistChat,
        consent: ConsentBox = ConsentBox(.allowed, chat: .allowed)
    ) -> ChatModel {
        ChatModel(context: container.mainContext, stylist: stylist, consent: AIConsentModel(store: consent))
    }

    private func brief() -> ChatBrief {
        ChatBrief(
            closet: [], preferences: StylePreferences(), temperatureFeel: .average,
            temperatureUnit: .celsius, weather: nil, today: Date(timeIntervalSince1970: 1_790_000_000)
        )
    }

    private func stored() throws -> [ChatMessage] {
        try container.mainContext.fetch(FetchDescriptor<ChatMessage>(sortBy: [SortDescriptor(\.order)]))
    }

    @Test func aPhotoBeingPreparedCanBeCancelled() async {
        let model = model(HeldStylistChat())
        let (started, start) = AsyncStream<Void>.makeStream()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let preparing = Task {
            await model.attach {
                start.yield()
                for await _ in gate {}
                return Data([7])
            }
        }
        for await _ in started {
            break
        }
        #expect(!model.canSend)

        model.removeAttachment()
        #expect(model.canSend)
        open.finish()
        await preparing.value

        #expect(model.attachment == nil)
        #expect(model.canSend)
    }

    @Test func aPhotoReadyAfterAClearIsDropped() async {
        let model = model(HeldStylistChat())
        let (started, start) = AsyncStream<Void>.makeStream()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let preparing = Task {
            await model.attach {
                start.yield()
                for await _ in gate {}
                return Data([7])
            }
        }
        for await _ in started {
            break
        }

        model.clear()
        open.finish()
        await preparing.value

        #expect(model.attachment == nil)
    }

    @Test func aPhotoThatCantBeUsedSaysSo() async {
        let model = model(HeldStylistChat())
        await model.attach { throw ImagePipelineError.unreadableImage }
        #expect(model.attachment == nil)
        #expect(model.failure == .unusablePhoto)
    }

    @Test func theDraftIsClearedOnlyOnceTheMessageIsStored() async throws {
        let refused = model(HeldStylistChat(), consent: ConsentBox(.allowed, chat: .declined))
        refused.draft = "Dinner?"
        await refused.sendDraft(brief: brief())
        #expect(refused.draft == "Dinner?")

        let model = model(HeldStylistChat())
        model.draft = "Dinner?"
        await model.sendDraft(brief: brief())
        #expect(model.draft.isEmpty)
        #expect(try stored().first?.text == "Dinner?")
    }

    @Test func aNewChatClearsTheDraft() {
        let model = model(HeldStylistChat())
        model.draft = "Half a thought"
        model.clear()
        #expect(model.draft.isEmpty)
    }

    /// A photo chosen to replace the attached one: until it's ready, nothing is sent, or it would go with the old one.
    @Test func nothingIsSentWhileAPhotoIsPrepared() async {
        let stylist = HeldStylistChat()
        let model = model(stylist)
        await model.attach { Data([1]) }
        #expect(model.attachment == Data([1]))

        let (started, start) = AsyncStream<Void>.makeStream()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let preparing = Task {
            await model.attach {
                start.yield()
                for await _ in gate {}
                return Data([2])
            }
        }
        for await _ in started {
            break
        }
        model.draft = "How's this?"
        #expect(!model.canSend)
        await model.sendDraft(brief: brief())
        #expect(stylist.calls.isEmpty)

        open.finish()
        await preparing.value
        await model.sendDraft(brief: brief())
        #expect(stylist.calls.map(\.photo) == [Data([2])])
    }
}
