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

    private func photos(_ model: ChatModel) -> [Data?] {
        model.attachments.map(\.photo)
    }

    private func ready(_ byte: UInt8) -> @MainActor () async throws -> Data {
        { Data([byte]) }
    }

    @Test func aPhotoBeingPreparedCanBeCancelled() async throws {
        let model = model(HeldStylistChat())
        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(7)]) }
        await held.waitForStart(1)
        #expect(!model.canSend)

        try model.removeAttachment(#require(model.attachments.first?.id))
        #expect(model.canSend)
        held.release(7)
        await preparing.value

        #expect(model.attachments.isEmpty)
        #expect(model.failure == nil)
        #expect(model.canSend)
    }

    @Test func aPhotoReadyAfterAClearIsDropped() async {
        let model = model(HeldStylistChat())
        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(7)]) }
        await held.waitForStart(1)

        model.clear()
        held.release(7)
        await preparing.value

        #expect(model.attachments.isEmpty)
    }

    @Test func aPhotoThatCantBeUsedSaysSo() async {
        let model = model(HeldStylistChat())
        await model.attach([{ throw ImagePipelineError.unreadableImage }])
        #expect(model.attachments.isEmpty)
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

    /// Another photo picked while one is attached: until it's ready, nothing is sent, or the message would go
    /// without it.
    @Test func nothingIsSentWhileAPhotoIsPrepared() async {
        let stylist = HeldStylistChat()
        let model = model(stylist)
        await model.attach([ready(1)])
        #expect(photos(model) == [Data([1])])

        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(2)]) }
        await held.waitForStart(1)
        model.draft = "How's this?"
        #expect(!model.canSend)
        await model.sendDraft(brief: brief())
        #expect(stylist.calls.isEmpty)

        held.release(2)
        await preparing.value
        #expect(model.canSend)
        await model.sendDraft(brief: brief())
        #expect(stylist.calls.map(\.photos) == [[Data([1]), Data([2])]])
    }

    // MARK: Several photos

    /// Picked together, the photos keep the order they were picked in, however they finish: a later one from the
    /// phone is often ready before an earlier one from iCloud.
    @Test func photosReadyOutOfOrderKeepTheOrderPicked() async {
        let model = model(HeldStylistChat())
        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(1), held.photo(2), held.photo(3), held.photo(4)]) }
        await held.waitForStart(4)
        #expect(model.attachments.count == 4)
        #expect(model.isPreparingPhoto)

        for byte in [4, 2, 3, 1] as [UInt8] {
            held.release(byte)
        }
        await preparing.value

        #expect(photos(model) == [Data([1]), Data([2]), Data([3]), Data([4])])
        #expect(!model.isPreparingPhoto)
    }

    @Test func aPhotoThatCantBeUsedGivesBackItsPlaceAndTheOthersStay() async {
        let model = model(HeldStylistChat())
        await model.attach([ready(1), { throw ImagePipelineError.unreadableImage }, ready(3)])

        #expect(photos(model) == [Data([1]), Data([3])])
        #expect(model.failure == .unusablePhoto)
        #expect(model.photosLeft == 2)
    }

    /// One photo that couldn't be prepared says why in its own words, as a single photo always has.
    @Test func aPhotoThatCouldntBeLoadedOfflineSaysSo() async {
        let model = model(HeldStylistChat())
        await model.attach([ready(1), { throw URLError(.notConnectedToInternet) }])

        #expect(photos(model) == [Data([1])])
        #expect(model.failure == .offline)
    }

    @Test func twoPhotosThatCantBeUsedAreToldOnce() async {
        let model = model(HeldStylistChat())
        let unusable: @MainActor () async throws -> Data = { throw ImagePipelineError.unreadableImage }
        await model.attach([unusable, ready(2), unusable])

        #expect(photos(model) == [Data([2])])
        #expect(model.failure == .unusablePhotos)
        #expect(model.failure?.message == "Couldn't use some of the photos you picked. Try others.")
    }

    @Test func removingOneWhileOthersPrepareRemovesOnlyThatOne() async throws {
        let model = model(HeldStylistChat())
        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(1), held.photo(2), held.photo(3)]) }
        await held.waitForStart(3)

        try model.removeAttachment(#require(model.attachments.dropFirst().first?.id))
        #expect(model.attachments.count == 2)
        for byte in [1, 2, 3] as [UInt8] {
            held.release(byte)
        }
        await preparing.value

        #expect(photos(model) == [Data([1]), Data([3])])
        #expect(model.failure == nil)
    }

    @Test func aNewChatDropsEveryPhotoStillPreparing() async {
        let model = model(HeldStylistChat())
        await model.attach([ready(1)])
        let held = HeldPhotos()
        let preparing = Task { await model.attach([held.photo(2), held.photo(3)]) }
        await held.waitForStart(2)

        model.clear()
        held.release(3)
        held.release(2)
        await preparing.value

        #expect(model.attachments.isEmpty)
        #expect(model.photosLeft == ChatModel.maxPhotos)
    }

    /// The library picker asks for as many as are left, and the model takes no more than that whichever way they
    /// come: picked together, or one more from the camera.
    @Test func aFifthPhotoIsRefused() async {
        let model = model(HeldStylistChat())
        let held = HeldPhotos()
        let counted = held.counted
        await model.attach([counted(1), counted(2), counted(3)])
        #expect(model.photosLeft == 1)
        #expect(model.canAttach)

        await model.attach([counted(4), counted(5)])
        #expect(photos(model) == [Data([1]), Data([2]), Data([3]), Data([4])])
        #expect(held.prepared.sorted() == [1, 2, 3, 4])
        #expect(model.photosLeft == 0)
        #expect(!model.canAttach)

        await model.attach([counted(6)])
        #expect(model.attachments.count == 4)
        #expect(held.prepared.sorted() == [1, 2, 3, 4])
    }

    @Test func aMessageWithMoreThanFourPhotosIsNotSent() async throws {
        let stylist = HeldStylistChat()
        let model = model(stylist)
        await model.send("Which?", photos: (1 ... 5).map { Data([$0]) }, brief: brief())

        #expect(stylist.calls.isEmpty)
        #expect(try stored().isEmpty)
    }

    @Test func fourPhotosAreStoredInOrderAndTheComposerIsCleared() async throws {
        let stylist = HeldStylistChat()
        let model = model(stylist)
        let four = (1 ... 4).map { Data([$0]) }
        await model.attach(four.map { photo in { photo } })
        model.draft = "Which one?"

        await model.sendDraft(brief: brief())

        let message = try #require(try stored().first)
        #expect(message.photos == four)
        #expect(message.photo == four[0])
        #expect(stylist.calls.map(\.photos) == [four])
        #expect(model.attachments.isEmpty)
        #expect(model.draft.isEmpty)
    }

    @Test func retrySendsTheStoredPhotosAndRemoveDeletesThem() async throws {
        let stylist = HeldStylistChat(answers: [
            .failure(.api(status: 529, type: "overloaded_error", message: nil)),
            .failure(.api(status: 529, type: "overloaded_error", message: nil)),
        ])
        let model = model(stylist)
        let four = (1 ... 4).map { Data([$0]) }
        await model.send("", photos: four, brief: brief())
        #expect(model.pending?.photos == four)

        await model.retry(brief: brief())
        #expect(stylist.calls.map(\.photos) == [four, four])
        #expect(stylist.calls.map(\.message) == ["", ""])

        model.removePending()
        #expect(try stored().isEmpty)
        #expect(model.pending == nil)
    }
}

/// Photos prepared only when a test lets each through, so it decides the order they're ready in; or at once, counted.
@MainActor
private final class HeldPhotos {
    private var gates: [UInt8: AsyncStream<Void>.Continuation] = [:]
    private var startWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private(set) var started = 0

    /// A preparation that returns `Data([byte])` once `release(byte)` is called.
    func photo(_ byte: UInt8) -> @MainActor () async throws -> Data {
        let (gate, open) = AsyncStream<Void>.makeStream()
        gates[byte] = open
        return {
            self.started += 1
            let reached = self.startWaiters.filter { $0.count <= self.started }
            self.startWaiters.removeAll { $0.count <= self.started }
            reached.forEach { $0.continuation.resume() }
            for await _ in gate {}
            return Data([byte])
        }
    }

    /// Photos prepared at once, in the order their preparation ran, which the task group doesn't fix.
    private(set) var prepared: [UInt8] = []

    /// A preparation that returns `Data([byte])` straight away, noting that it ran.
    func counted(_ byte: UInt8) -> @MainActor () async throws -> Data {
        {
            self.prepared.append(byte)
            return Data([byte])
        }
    }

    func release(_ byte: UInt8) {
        gates[byte]?.finish()
    }

    /// Returns once `count` preparations have started.
    func waitForStart(_ count: Int) async {
        guard started < count else { return }
        await withCheckedContinuation { startWaiters.append((count, $0)) }
    }
}
