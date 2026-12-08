import FitEngine
import Foundation
import os
import SwiftData
import Testing
@testable import FitMe

@MainActor
struct ChatModelTests {
    let container = try! Persistence.makeInMemoryContainer()

    private static func piece(_ id: String, _ name: String, _ category: ItemCategory, available: Bool = true) -> Item {
        Item(
            id: id, name: name, category: category, colors: [ItemColor(hex: "#1F2A44")],
            formality: 3, warmth: 2, isAvailable: available
        )
    }

    private let shirt = piece("s", "White oxford", .top)
    private let chinos = piece("c", "Beige chinos", .bottom)
    private let loafers = piece("l", "Brown loafers", .shoes)
    private let blazer = piece("b", "Navy blazer", .midLayer)
    private let tee = piece("t", "Grey tee", .top)

    private var closet: [Item] {
        [loafers, tee, chinos, blazer, shirt]
    }

    private func brief(closet: [Item]? = nil, weather: Weather? = nil) -> ChatBrief {
        ChatBrief(
            closet: closet ?? self.closet, preferences: StylePreferences(), temperatureFeel: .average,
            temperatureUnit: .celsius, weather: weather, today: Date(timeIntervalSince1970: 1_790_000_000)
        )
    }

    private func model(
        _ stylist: HeldStylistChat,
        consent: ConsentBox = ConsentBox(.allowed, chat: .allowed)
    ) -> ChatModel {
        ChatModel(context: container.mainContext, stylist: stylist, consent: AIConsentModel(store: consent))
    }

    private func stored() throws -> [ChatMessage] {
        try container.mainContext.fetch(FetchDescriptor<ChatMessage>(sortBy: [SortDescriptor(\.order)]))
    }

    private var dinner: ChatOutfit {
        ChatOutfit(outfit: Outfit(items: [shirt, chinos, loafers]), occasion: .date, why: "Easy and sharp.")
    }

    // MARK: Sending

    @Test func aMessageIsStoredThenItsAnswerWithItsOutfits() async throws {
        let stylist = HeldStylistChat(answers: [
            .success(ChatReply(text: "Try this.", photoDescription: "Navy tee, jeans", outfits: [dinner])),
        ])
        let model = model(stylist)

        await model.send("  Dinner tonight?  ", photos: [Data([1])], brief: brief())

        let messages = try stored()
        #expect(messages.map(\.author) == [.user, .stylist])
        #expect(messages.map(\.text) == ["Dinner tonight?", "Try this."])
        #expect(messages[0].photo == Data([1]))
        #expect(messages[0].photos == [Data([1])])
        #expect(messages[0].photoDescription == "Navy tee, jeans")
        #expect(messages[1].outfits == [StoredChatOutfit(
            itemIDs: ["s", "c", "l"], names: ["White oxford", "Beige chinos", "Brown loafers"],
            occasion: "date", why: "Easy and sharp."
        )])
        #expect(model.messages.map(\.text) == ["Dinner tonight?", "Try this."])
        #expect(model.pending == nil)
        #expect(stylist.calls.first?.message == "Dinner tonight?")
        #expect(stylist.calls.first?.photos == [Data([1])])
    }

    @Test func theServiceGetsTheClosetInAStableOrderAndTheWeatherOnlyWhenKnown() async throws {
        let stylist = HeldStylistChat()
        let model = model(stylist)
        await model.send("Hi", photos: [], brief: brief())
        let call = try #require(stylist.calls.first)
        #expect(call.brief.closet.map(\.id) == ["b", "t", "s", "c", "l"])
        #expect(call.brief.weather == nil)

        let rainy = Weather(feelsLikeC: 9, precipitationChance: 0.8)
        await model.send("And now?", photos: [], brief: brief(closet: closet.reversed(), weather: rainy))
        #expect(stylist.calls.last?.brief.closet.map(\.id) == ["b", "t", "s", "c", "l"])
        #expect(stylist.calls.last?.brief.weather == rainy)
    }

    @Test func theHistoryReadsAsTextWithPhotosAndOutfitsByTheirStoredNames() async throws {
        let stylist = HeldStylistChat(answers: [
            .success(ChatReply(text: "Nice.", photoDescription: "Navy tee, jeans", outfits: [dinner])),
            .success(ChatReply(text: "Fine.", photoDescription: nil, outfits: [])),
            .success(ChatReply(text: "Sure.", photoDescription: nil, outfits: [])),
        ])
        let model = model(stylist)
        await model.send("", photos: [Data([1])], brief: brief())
        await model.send("And this?", photos: [Data([2])], brief: brief())

        // A piece renamed since: the history says what the stylist showed then.
        var renamed = closet
        renamed[4].name = "Crisp white shirt"
        await model.send("With a hat?", photos: [], brief: brief(closet: renamed))

        let history = try #require(stylist.calls.last?.history)
        #expect(history.map(\.user) == [
            ChatExchange.photoOnlyText + "\n[Photo: Navy tee, jeans]",
            "And this?\n[Photo]",
        ])
        #expect(history.map(\.stylist) == [
            "Nice.\nOutfit (Date): White oxford, Beige chinos, Brown loafers. Easy and sharp.",
            "Fine.",
        ])
    }

    /// Several photos are described one clause each, and later turns say how many there were, so "the second one"
    /// still means something once the photos are no longer sent.
    @Test func severalPhotosReadInTheHistoryAsTheirDescription() async throws {
        let described = "Photo 1: navy blazer, grey trousers; Photo 2: green bomber, jeans"
        let stylist = HeldStylistChat(answers: [
            .success(ChatReply(text: "The first.", photoDescription: described, outfits: [])),
            .success(ChatReply(text: "Fine.", photoDescription: nil, outfits: [])),
        ])
        let model = model(stylist)
        await model.send("", photos: [Data([1]), Data([2])], brief: brief())
        await model.send("Which?", photos: [Data([3]), Data([4]), Data([5])], brief: brief())
        await model.send("And the second one?", photos: [], brief: brief())

        #expect(try stored().first?.photoDescription == described)
        let history = try #require(stylist.calls.last?.history)
        #expect(history.map(\.user) == [
            ChatExchange.photosOnlyText + "\n[2 photos: \(described)]",
            "Which?\n[3 photos]",
        ])
    }

    @Test func onlyCompletedExchangesAreInTheHistoryAtMostTen() throws {
        let context = container.mainContext
        // Twelve exchanges, then an unanswered message removed in between.
        var order = 0
        for index in 1 ... 12 {
            context.insert(ChatMessage(order: order, author: .user, text: "Q\(index)"))
            context.insert(ChatMessage(order: order + 1, author: .stylist, text: "A\(index)"))
            order += 2
        }
        context.insert(ChatMessage(order: order, author: .user, text: "Lost"))
        context.insert(ChatMessage(order: order + 1, author: .user, text: "Now"))
        try context.save()

        let messages = try stored()
        let history = try ChatModel.history(before: #require(messages.last), in: messages)
        #expect(history.map(\.user) == (3 ... 12).map { "Q\($0)" })
        #expect(history.map(\.stylist) == (3 ... 12).map { "A\($0)" })
    }

    @Test(arguments: [
        (AIConsent.allowed, AIConsent.notAsked),
        (.allowed, .declined),
        (.declined, .allowed),
        (.notAsked, .allowed),
    ])
    func nothingIsSentWithoutBothPermissions(claude: AIConsent, chat: AIConsent) async throws {
        let stylist = HeldStylistChat()
        let model = model(stylist, consent: ConsentBox(claude, chat: chat))

        await model.send("Hi", photos: [], brief: brief())

        #expect(!model.canSend)
        #expect(stylist.calls.isEmpty)
        #expect(try stored().isEmpty)
    }

    @Test func aSecondMessageWaitsForTheFirstsAnswer() async throws {
        let stylist = HeldStylistChat(held: true)
        let model = model(stylist)
        let first = Task { await model.send("First", photos: [], brief: brief()) }
        await stylist.waitForCall()

        #expect(model.isWaiting)
        #expect(model.pending == nil)
        #expect(!model.canSend)
        // Until the second send has returned, or reached the stylist if it wasn't refused: either way the test goes
        // on, so a regression fails instead of waiting at the gate.
        let second = Task { await model.send("Second", photos: [], brief: brief()) }
        let (settled, settle) = AsyncStream<Void>.makeStream()
        Task {
            await second.value
            settle.yield()
        }
        Task {
            await stylist.waitForCall(2)
            settle.yield()
        }
        for await _ in settled {
            break
        }
        stylist.release()
        await first.value
        await second.value

        #expect(stylist.calls.count == 1)
        #expect(try stored().map(\.text) == ["First", "Sure."])
    }

    @Test func aLongMessageIsCut() async throws {
        let stylist = HeldStylistChat()
        await model(stylist).send(String(repeating: "a", count: 2500), photos: [], brief: brief())
        #expect(stylist.calls.first?.message.count == ChatModel.maxLength)
        #expect(try stored().first?.text.count == ChatModel.maxLength)
    }

    // MARK: Failure

    @Test func aFailedMessageStaysAndIsSentAgainOnce() async throws {
        let stylist = HeldStylistChat(answers: [
            .failure(.api(status: 529, type: "overloaded_error", message: nil)),
            .success(ChatReply(text: "Here.", photoDescription: nil, outfits: [])),
        ])
        let model = model(stylist)

        await model.send("Dinner?", photos: [], brief: brief())
        #expect(model.pending?.text == "Dinner?")
        #expect(model.pendingFailure == .busy)
        #expect(!model.canSend)

        await model.retry(brief: brief())
        #expect(stylist.calls.map(\.message) == ["Dinner?", "Dinner?"])
        #expect(try stored().map(\.text) == ["Dinner?", "Here."])
        #expect(model.pending == nil)
        #expect(model.canSend)
    }

    @Test func aFailedMessageCanBeRemoved() async throws {
        let model = model(HeldStylistChat(answers: [.failure(.refusal(category: nil))]))
        await model.send("Dinner?", photos: [], brief: brief())
        #expect(model.pendingFailure == .declined)
        // The stylist would decline it again.
        #expect(!model.canRetry)
        await model.retry(brief: brief())
        #expect(model.isWaiting == false)

        model.removePending()

        #expect(try stored().isEmpty)
        #expect(model.pending == nil)
        #expect(model.canSend)
    }

    /// The app closed while a message waited: next time, it's there, not sent.
    @Test func aMessageLeftWaitingIsNotSentAfterARelaunch() throws {
        container.mainContext.insert(ChatMessage(order: 0, author: .user, text: "Hello?"))
        try container.mainContext.save()

        let model = model(HeldStylistChat())

        #expect(model.pending?.text == "Hello?")
        #expect(model.pendingFailure == .notSent)
        #expect(!model.canSend)
    }

    // MARK: A new chat

    @Test func anAnswerForAClearedConversationIsDropped() async throws {
        let stylist = HeldStylistChat(held: true)
        let model = model(stylist)
        let sending = Task { await model.send("Hi", photos: [], brief: brief()) }
        await stylist.waitForCall()

        model.clear()
        stylist.release()
        await sending.value

        #expect(try stored().isEmpty)
        #expect(model.messages.isEmpty)
        #expect(!model.isWaiting)
        #expect(model.canSend)
    }

    /// "New chat" while a message is on its way stops its request: the deleted message isn't sent, and its
    /// cancellation isn't shown as a failure.
    @Test func aNewChatCancelsTheTurnInFlight() async throws {
        let stylist = HeldStylistChat(held: true)
        let model = model(stylist)
        let sending = Task { await model.send("Hi", photos: [Data([1])], brief: brief()) }
        await stylist.waitForCall()

        model.clear()
        stylist.release()
        await sending.value

        #expect(stylist.cancelled == [true])
        #expect(model.failure == nil)
        #expect(try stored().isEmpty)
    }

    // MARK: An outfit shown earlier

    @Test func anOutfitShownEarlierIsRebuiltOnlyWithEveryPieceThere() {
        let stored = StoredChatOutfit(dinner)
        #expect(ChatModel.outfit(stored, in: closet) == Outfit(items: [shirt, chinos, loafers]))

        #expect(ChatModel.outfit(stored, in: [shirt, chinos]) == nil, "deleted")
        var inLaundry = closet
        inLaundry[4].isAvailable = false
        #expect(ChatModel.outfit(stored, in: inLaundry) == nil, "in the laundry")

        // The shoes retagged as an accessory since: the outfit would be left without shoes.
        var retagged = closet
        retagged[0].category = .accessory
        #expect(ChatModel.outfit(stored, in: retagged) == nil, "no longer holds together")
        retagged[0].category = .bag
        #expect(ChatModel.outfit(stored, in: retagged) == nil, "shoes turned into a bag")
    }
}
