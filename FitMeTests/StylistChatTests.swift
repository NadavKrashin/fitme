import FitEngine
import Foundation
import Testing
@testable import FitMe

struct StylistChatTests {
    private static func piece(
        _ name: String,
        _ category: ItemCategory,
        _ hex: String,
        formality: Int = 3,
        isAvailable: Bool = true
    ) -> Item {
        Item(
            id: name, name: name, category: category, colors: [ItemColor(hex: hex)],
            formality: formality, warmth: 2, isAvailable: isAvailable
        )
    }

    private let shirt = piece("White oxford shirt", .top, "#F7F7F5")
    private let inLaundry = piece("Pink tee", .top, "#F2B8C6", isAvailable: false)
    private let chinos = piece("Beige chinos", .bottom, "#C8B48F")
    private let sunglasses = piece("Sunglasses", .accessory, "#101010")
    private let loafers = piece("Brown loafers", .shoes, "#6B4226")
    private let tee = piece("Navy tee", .top, "#1F2A44", formality: 1)
    private let sneakers = piece("White sneakers", .shoes, "#F4F4F2", formality: 2)
    private let tote = piece("Black tote", .bag, "#1A1A1A")
    private let crossbody = piece("Tan crossbody", .bag, "#B98A5A")
    private let belt = piece("Brown belt", .belt, "#6B4226")

    /// Numbered 1 shirt, 2 chinos, 3 loafers, 4 tee, 5 sneakers, 6 tote, 7 crossbody, 8 belt: the piece in the
    /// laundry and the sunglasses (not styled) are left out.
    private var closet: [Item] {
        [shirt, inLaundry, chinos, sunglasses, loafers, tee, sneakers, tote, crossbody, belt]
    }

    private var today: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 12)) ?? .distantPast
    }

    private func brief(
        closet: [Item]? = nil,
        preferences: StylePreferences = StylePreferences(),
        weather: Weather? = nil
    ) -> ChatBrief {
        ChatBrief(
            closet: closet ?? self.closet, preferences: preferences, temperatureFeel: .average,
            temperatureUnit: .celsius, weather: weather, today: today
        )
    }

    private static let emptyAnswer = #"{"reply":"Sure.","photo":"","outfits":[]}"#

    /// Sends one message through the real client and returns the request it made, as JSON.
    private func sent(
        _ message: String = "Something for dinner?",
        photos: [Data] = [],
        history: [ChatExchange] = [],
        brief: ChatBrief? = nil
    ) async throws -> (request: URLRequest, json: [String: Any]) {
        let transport = RecordingTransport(body: messagesResponse(text: Self.emptyAnswer))
        let chat = ClaudeStylistChat(client: ClaudeClient(
            access: OwnKeyAccess(apiKey: { "sk-test" }),
            transport: transport
        ))
        _ = try await chat.reply(to: message, photos: photos, history: history, brief: brief ?? self.brief())
        let request = try #require(await transport.requests.first)
        let body = try #require(request.httpBody)
        return try (request, #require(JSONSerialization.jsonObject(with: body) as? [String: Any]))
    }

    private func messages(_ json: [String: Any]) throws -> [[String: Any]] {
        try #require(json["messages"] as? [[String: Any]])
    }

    private func types(_ message: [String: Any]) -> [String?] {
        (message["content"] as? [[String: Any]] ?? []).map { $0["type"] as? String }
    }

    private func text(_ message: [String: Any]) -> String? {
        (message["content"] as? [[String: Any]])?.first?["text"] as? String
    }

    // MARK: The request

    @Test func sendsTheChatFeatureWithItsLimits() async throws {
        let (request, json) = try await sent()
        #expect(request.value(forHTTPHeaderField: "x-fitme-feature") == "chat")
        #expect(json["model"] as? String == ClaudeStylist.model)
        #expect(json["max_tokens"] as? Int == 4000)
        #expect((json["output_config"] as? [String: Any])?["effort"] as? String == "medium")
    }

    @Test func theSystemPromptNumbersTheStyledAvailablePieces() async throws {
        let system = try #require(try await sent().json["system"] as? String)

        #expect(system.contains("\n1: " + ClaudeStylist.describe(shirt) + "\n"))
        #expect(system.contains("\n2: " + ClaudeStylist.describe(chinos) + "\n"))
        #expect(system.contains("\n8: " + ClaudeStylist.describe(belt)))
        #expect(!system.contains("\n9: "))
        #expect(!system.contains("Pink tee"))
        #expect(!system.contains("Sunglasses"))
        #expect(system.contains("Today is Friday, December 4, 2026."))
    }

    @Test func aClosetOverTheListIsCutWithACount() async throws {
        let many = (1 ... 205).map { Self.piece("Tee \($0)", .top, "#1F2A44") }
        let system = try #require(try await sent(brief: brief(closet: many)).json["system"] as? String)
        #expect(system.contains("\n200: " + ClaudeStylist.describe(many[199])))
        #expect(!system.contains("Tee 201"))
        #expect(system.contains("(5 more pieces aren't listed.)"))
    }

    /// The prompt names the words a photo sent alone carries, from the same constant, so the two can't drift.
    @Test func thePromptKnowsThePhotoOnlyText() {
        #expect(ClaudeStylistChat.instructions.contains("\"\(ChatExchange.photoOnlyText)\""))
        #expect(ClaudeStylistChat.instructions.contains("\"\(ChatExchange.photosOnlyText)\""))
    }

    @Test func anEmptyClosetIsSaid() async throws {
        let system = try #require(try await sent(brief: brief(closet: [inLaundry])).json["system"] as? String)
        #expect(system.contains("The closet is empty"))
        #expect(!system.contains("\n1: "))
    }

    @Test func theWeatherIsToldOnlyWhenKnown() async throws {
        let rainy = Weather(feelsLikeC: 9.4, precipitationChance: 0.8, dayRange: 7 ... 16)
        let withWeather = try #require(try await sent(brief: brief(weather: rainy)).json["system"] as? String)
        #expect(withWeather.contains("The weather today: feels like 9°C, 7–16°C over the day, rain likely."))

        let without = try #require(try await sent().json["system"] as? String)
        #expect(!without.contains("weather today"))
        #expect(!without.contains("feels like"))
    }

    @Test func theTasteStatedIsToldAndNothingElse() async throws {
        let taste = StylePreferences(lovedColors: [.navy], avoidedColors: [.pink], styles: [.classic], fit: .relaxed)
        let system = try #require(try await sent(brief: brief(preferences: taste)).json["system"] as? String)
        let stated = "The user's taste: loves navy; avoids pink; leans classic in style; prefers a relaxed fit."
        #expect(system.contains(stated))
        let fitted = StylePreferences(fit: .fitted)
        let fittedSystem = try #require(try await sent(brief: brief(preferences: fitted)).json["system"] as? String)
        #expect(fittedSystem.contains("The user's taste: prefers a fitted cut."))

        let unstated = try #require(try await sent().json["system"] as? String)
        #expect(!unstated.contains("The user's taste"))
    }

    @Test func earlierExchangesAlternateAndEndWithTheNewMessage() async throws {
        let history = [
            ChatExchange(user: "Hi", stylist: "Hello."),
            ChatExchange(user: "Dinner?", stylist: "The oxford and chinos."),
        ]
        let sentMessages = try await messages(sent("And with a belt?", history: history).json)

        #expect(sentMessages.map { $0["role"] as? String } == ["user", "assistant", "user", "assistant", "user"])
        #expect(sentMessages.map(text) == ["Hi", "Hello.", "Dinner?", "The oxford and chinos.", "And with a belt?"])
    }

    @Test func onlyTheTenMostRecentExchangesAreSent() async throws {
        let history = (1 ... 12).map { ChatExchange(user: "Question \($0)", stylist: "Answer \($0)") }
        let sentMessages = try await messages(sent(history: history).json)
        #expect(sentMessages.count == 21)
        #expect(text(sentMessages[0]) == "Question 3")
    }

    @Test func thePhotoGoesOnlyWithTheNewMessage() async throws {
        let history = [ChatExchange(user: "Hi", stylist: "Hello.")]
        let sentMessages = try await messages(sent("How's this?", photos: [Data([0xFF, 0xD8])], history: history).json)

        #expect(sentMessages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        #expect(sentMessages.map(text) == ["Hi", "Hello.", "How's this?"])
        #expect(sentMessages.dropLast().map(types) == [["text"], ["text"]])
        let last = try #require(sentMessages.last)
        #expect(types(last) == ["text", "image"])
        #expect(text(last) == "How's this?")
    }

    @Test func aPhotoAloneCarriesTheFixedText() async throws {
        let last = try #require(try await messages(sent("  ", photos: [Data([0xFF, 0xD8])]).json).last)
        #expect(types(last) == ["text", "image"])
        #expect(text(last) == ChatExchange.photoOnlyText)
    }

    /// Several photos each follow their number, as the prompt and the answer's "Photo 1: …" name them.
    @Test func fourPhotosFollowTheTextEachAfterItsNumber() async throws {
        let four = (1 ... 4).map { Data([0xFF, 0xD8, 0xFF, $0]) }
        let last = try #require(try await messages(sent("Which is best?", photos: four).json).last)

        #expect(types(last) == ["text", "text", "image", "text", "image", "text", "image", "text", "image"])
        let blocks = last["content"] as? [[String: Any]] ?? []
        #expect(blocks.compactMap { $0["text"] as? String }
            == ["Which is best?", "Photo 1:", "Photo 2:", "Photo 3:", "Photo 4:"])
        let sources = (last["content"] as? [[String: Any]] ?? []).compactMap { $0["source"] as? [String: Any] }
        #expect(sources.compactMap { $0["data"] as? String } == four.map { $0.base64EncodedString() })
    }

    @Test func photosAloneCarryThePluralText() async throws {
        let last = try #require(try await messages(sent("", photos: [Data([0xFF, 0xD8]), Data([0xFF, 0xD9])]).json)
            .last)
        #expect(text(last) == ChatExchange.photosOnlyText)
        #expect(ChatExchange.photoOnlyText(photos: 1) == "What do you think of what I'm wearing?")
        #expect(ChatExchange.photoOnlyText(photos: 2) == "What do you think of what I'm wearing in these photos?")
    }

    /// Four photos at the most `ChatPhoto` makes, with the longest system prompt and text the chat sends: the body
    /// the client signs must fit under the proxy's cap (`maxBodyBytes`, 4,500,000 bytes), or the message could
    /// never be sent.
    @Test func fourPhotosAtTheirLargestFitUnderTheProxysBodyCap() async throws {
        // Every byte value in turn, so the base64 holds its share of "/", which JSON writes as two characters.
        let four = (0 ..< 4).map { photo in
            Data([0xFF, 0xD8, 0xFF] + (3 ..< ChatPhoto.maxBytes).map { UInt8(truncatingIfNeeded: $0 &* 167 &+ photo) })
        }
        // Names in Hebrew: two bytes each in UTF-8 where the proxy counts one.
        let name = String(repeating: "חולצה ", count: 15)
        let many = (1 ... 200).map { Self.piece("\(name)\($0)", .top, "#1F2A44") }
        let longest = ChatBrief(
            closet: many,
            preferences: StylePreferences(
                lovedColors: Set(ColorFamily.allCases).filter { $0.rawValue < "m" },
                avoidedColors: Set(ColorFamily.allCases).filter { $0.rawValue >= "m" },
                styles: Set(StyleTag.allCases),
                fit: .relaxed
            ),
            temperatureFeel: .runsVeryCold,
            temperatureUnit: .fahrenheit,
            weather: Weather(feelsLikeC: -12, precipitationChance: 0.9, dayRange: -15 ... -2),
            today: today
        )
        let words = String(repeating: "ש", count: 2000)
        // The longest message the chat lets be typed (`ChatModel.maxLength`), and ten exchanges that just fit the
        // text budget beside it.
        let exchange = ChatExchange(user: words, stylist: String(repeating: "ת", count: 1400))
        let history = Array(repeating: exchange, count: ClaudeStylistChat.maxExchanges)

        let (request, json) = try await sent(words, photos: four, history: history, brief: longest)
        let body = try #require(request.httpBody)

        // At the limits: every exchange kept, and the closet filling its budget.
        #expect(try messages(json).count == 21)
        #expect(try #require(json["system"] as? String).utf16.count > ClaudeStylistChat.closetBudget)
        #expect(try types(#require(try messages(json).last))
            == ["text", "text", "image", "text", "image", "text", "image", "text", "image"])
        #expect(body.count < 4_500_000, "\(body.count) bytes")
    }

    @Test func historyOverTheBudgetLosesItsOldestExchanges() async throws {
        let long = String(repeating: "a", count: 13000)
        let history = [
            ChatExchange(user: long, stylist: "Oldest."),
            ChatExchange(user: long, stylist: "Middle."),
            ChatExchange(user: long, stylist: "Newest."),
        ]
        let sentMessages = try await messages(sent(history: history).json)

        #expect(sentMessages.map(text) == [long, "Middle.", long, "Newest.", "Something for dinner?"])
    }

    /// Long names make long lines: the closet is listed only as far as the proxy's cap on the system prompt allows,
    /// and the numbers the reply uses are the ones listed.
    @Test func longNamesKeepTheSystemPromptUnderTheProxysCap() async throws {
        let name = String(repeating: "Long name ", count: 15)
        let many = (1 ... 200).map { Self.piece("\(name)\($0)", .top, "#1F2A44") }
        // Everything else the prompt can say, at its longest.
        let colors = Set(ColorFamily.allCases)
        let taste = StylePreferences(
            lovedColors: colors.filter { $0.rawValue < "m" },
            avoidedColors: colors.filter { $0.rawValue >= "m" },
            styles: Set(StyleTag.allCases),
            fit: .relaxed
        )
        let rainy = Weather(feelsLikeC: -12, precipitationChance: 0.9, dayRange: -15 ... -2)
        let longest = ChatBrief(
            closet: many,
            preferences: taste,
            temperatureFeel: .runsVeryCold,
            temperatureUnit: .fahrenheit,
            weather: rainy,
            today: today
        )
        let system = try #require(try await sent(brief: longest).json["system"] as? String)
        #expect(system.utf16.count < 40000)
        #expect(system.contains("more pieces aren't listed."))

        let closet = NumberedCloset(many)
        let count = closet.pieces.count
        try #require(count > 0 && count < 200)
        #expect(system.contains("\n\(count): " + ClaudeStylist.describe(many[count - 1])))
        #expect(!system.contains("\n\(count + 1): "))
        #expect(closet.pieces(numbered: [count]) == [many[count - 1]])
        #expect(closet.pieces(numbered: [count + 1]) == nil)
    }

    @Test func anEmptyMessageWithoutAPhotoIsNotSent() async {
        let transport = RecordingTransport(body: messagesResponse(text: Self.emptyAnswer))
        let chat = ClaudeStylistChat(client: ClaudeClient(
            access: OwnKeyAccess(apiKey: { "sk-test" }),
            transport: transport
        ))

        await #expect(throws: StylistChatError.emptyMessage) {
            try await chat.reply(to: " \n ", photos: [], history: [], brief: brief())
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test func aMessageOverTheBudgetIsNotSent() async {
        let transport = RecordingTransport(body: messagesResponse(text: Self.emptyAnswer))
        let chat = ClaudeStylistChat(client: ClaudeClient(
            access: OwnKeyAccess(apiKey: { "sk-test" }),
            transport: transport
        ))
        let tooLong = String(repeating: "a", count: ClaudeStylistChat.textBudget + 1)

        await #expect(throws: StylistChatError.messageTooLong) {
            try await chat.reply(to: tooLong, photos: [], history: [], brief: brief())
        }
        #expect(await transport.requests.isEmpty)
    }

    /// Numbers instead of an enum of pieces: the API compiles a schema once, so it must not change with the closet.
    @Test func theSchemaIsTheSameForEveryCloset() async throws {
        let schema = { (json: [String: Any]) throws -> Data in
            let format = try #require((json["output_config"] as? [String: Any])?["format"] as? [String: Any])
            return try JSONSerialization.data(withJSONObject: #require(format["schema"]), options: .sortedKeys)
        }
        let full = try await schema(sent().json)
        let small = try await schema(sent(brief: brief(closet: [tee, chinos, sneakers])).json)
        #expect(full == small)
    }
}

// MARK: The answer

extension StylistChatTests {
    private func answer(_ outfits: String, reply: String = "Try these.") -> String {
        #"{"reply":"\#(reply)","photo":"","outfits":[\#(outfits)]}"#
    }

    private func decode(_ outfits: String, reply: String = "Try these.", photoSent: Bool = false) throws -> ChatReply {
        try ClaudeStylistChat.decode(
            answer(outfits, reply: reply),
            closet: NumberedCloset(closet),
            photoSent: photoSent
        )
    }

    private func unreadable(_ reason: UnreadableAnswer) -> StylistChatError {
        .unreadableAnswer(reason)
    }

    private func proposal(_ pieces: [Int], _ occasion: String = "smartCasual", why: String = "Works.") -> String {
        #"{"pieces":\#(pieces),"occasion":"\#(occasion)","why":"\#(why)"}"#
    }

    @Test func aCompleteOutfitIsKeptWithItsOccasionAndWhy() throws {
        let reply = try decode(proposal([1, 2, 3, 8], "date", why: "Crisp and warm."))

        #expect(reply.text == "Try these.")
        #expect(reply.outfits == [ChatOutfit(
            outfit: Outfit(items: [shirt, chinos, loafers, belt]),
            occasion: .date,
            why: "Crisp and warm."
        )])
    }

    @Test func onlyTheFirstThreeOutfitsAreKept() throws {
        let reply = try decode([[1, 2, 3], [4, 2, 5], [1, 2, 5], [4, 2, 3]].map { proposal($0) }.joined(separator: ","))
        #expect(reply.outfits.map(\.outfit) == [
            Outfit(items: [shirt, chinos, loafers]),
            Outfit(items: [tee, chinos, sneakers]),
            Outfit(items: [shirt, chinos, sneakers]),
        ])
    }

    @Test func anOutfitWithAPieceNotInTheClosetIsDropped() throws {
        #expect(try decode(proposal([1, 2, 9])).outfits.isEmpty)
        #expect(try decode(proposal([0, 1, 2, 3])).outfits.isEmpty)
        #expect(try decode(proposal([1, 2, -3])).outfits.isEmpty)
    }

    @Test func anOutfitNamingAPieceTwiceIsDropped() throws {
        #expect(try decode(proposal([1, 2, 3, 3])).outfits.isEmpty)
    }

    @Test func theFirstExtraOfAKindIsKept() throws {
        let reply = try decode([proposal([1, 2, 3, 7, 6, 8]), proposal([4, 2, 5, 6, 7])].joined(separator: ","))
        #expect(reply.outfits.map(\.outfit.extras) == [[crossbody, belt], [tote]])
    }

    @Test func anOutfitThatDoesNotHoldTogetherIsDropped() throws {
        #expect(try decode(proposal([1, 4, 2, 3])).outfits.isEmpty, "two tops")
        #expect(try decode(proposal([1, 2])).outfits.isEmpty, "no shoes")
        #expect(try decode(proposal([1, 2, 3, 5])).outfits.isEmpty, "two pairs of shoes")
    }

    @Test func theSameClothesTwiceAreShownOnce() throws {
        let reply = try decode(
            [proposal([1, 2, 3], why: "First."), proposal([1, 2, 3, 8], why: "Again.")]
                .joined(separator: ",")
        )
        #expect(reply.outfits.map(\.why) == ["First."])
    }

    @Test func anUnknownOccasionOrUnreadableJSONIsAnError() {
        let party = answer(proposal([1, 2, 3], "party"))
        #expect(throws: unreadable(.notTheSchema(what: "dataCorrupted at outfits[0].occasion", length: party.count))) {
            try decode(proposal([1, 2, 3], "party"))
        }
        #expect(throws: unreadable(.notTheSchema(what: "dataCorrupted at the top", length: 9))) {
            try ClaudeStylistChat.decode("{\"reply\":", closet: NumberedCloset(closet), photoSent: false)
        }
    }

    @Test func anEmptyReplyNeedsAnOutfit() throws {
        #expect(throws: unreadable(.nothingToShow(proposed: 0))) { try decode("", reply: "  ") }
        #expect(throws: unreadable(.nothingToShow(proposed: 1))) { try decode(proposal([1, 2]), reply: "") }
        #expect(try decode(proposal([1, 2, 3]), reply: "").outfits.count == 1)
    }

    @Test func thePhotoLineIsKeptOnlyForAPhotoSent() throws {
        let answer = { (photo: String) in #"{"reply":"Nice.","photo":"\#(photo)","outfits":[]}"# }
        let described = { (photo: String, sent: Bool) in
            try ClaudeStylistChat.decode(answer(photo), closet: NumberedCloset(closet), photoSent: sent)
                .photoDescription
        }

        #expect(try described("  Navy tee, beige chinos ", true) == "Navy tee, beige chinos")
        #expect(try described("  ", true) == nil)
        #expect(try described("Navy tee", false) == nil)
    }

    @Test func repliesEndToEnd() async throws {
        let answer = #"{"reply":"The oxford.","photo":"","#
            + #""outfits":[{"pieces":[1,2,3],"occasion":"work","why":"Sharp."}]}"#
        let chat = ClaudeStylistChat(client: ClaudeClient(
            access: OwnKeyAccess(apiKey: { "sk-test" }),
            transport: RecordingTransport(body: messagesResponse(text: answer))
        ))

        let reply = try await chat.reply(to: "Work tomorrow?", photos: [], history: [], brief: brief())

        #expect(reply.text == "The oxford.")
        #expect(reply.outfits.map(\.outfit) == [Outfit(items: [shirt, chinos, loafers])])
        #expect(reply.outfits.first?.occasion == .work)
    }
}
