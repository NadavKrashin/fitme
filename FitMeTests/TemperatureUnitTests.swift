import FitEngine
import Foundation
import SwiftUI
import Testing
@testable import FitMe

/// Celsius or Fahrenheit on screen, from one setting; the engine, stored data and Claude's numbers stay Celsius.
@MainActor
struct TemperatureUnitTests {
    // MARK: The formatter

    @Test(arguments: [(0.0, 32), (20, 68), (-40, -40), (36.6, 98), (-2, 28)])
    func aTemperatureIsConvertedAndRounded(celsius: Double, fahrenheit: Int) {
        #expect(TemperatureUnit.fahrenheit.degrees(celsius) == fahrenheit)
    }

    @Test func celsiusRoundsToTheNearestDegree() {
        #expect(TemperatureUnit.celsius.degrees(36.6) == 37)
        #expect(TemperatureUnit.celsius.degrees(-4.6) == -5)
        #expect(TemperatureUnit.celsius.format(18.4) == "18°")
    }

    @Test func aRangeConvertsBothEnds() {
        #expect(TemperatureUnit.fahrenheit.formatRange(from: 12, to: 19) == "54–66°")
        #expect(TemperatureUnit.celsius.formatRange(from: 12, to: 19) == "12–19°")
    }

    @Test func aShownValueGoesBackToTheExactCelsius() {
        #expect(TemperatureUnit.fahrenheit.celsius(forShown: 69) == (69.0 - 32) * 5 / 9)
        #expect(TemperatureUnit.fahrenheit.celsius(forShown: 64) == 18)
        #expect(TemperatureUnit.fahrenheit.celsius(forShown: 68) == 20)
        #expect(TemperatureUnit.fahrenheit.value(20) == 68)
        #expect(TemperatureUnit.celsius.celsius(forShown: 21) == 21)
        #expect(TemperatureUnit.fahrenheit.range(TodayModel.temperatureRange) == 14 ... 104)
        #expect(TemperatureUnit.celsius.range(TodayModel.temperatureRange) == TodayModel.temperatureRange)
    }

    /// In Fahrenheit the slider moves one °F at a time: in Celsius steps it went 68, 70, 72, 73, and 69 couldn't be
    /// set.
    @Test func inFahrenheitTheSliderSetsEveryDegree() {
        let model = makeTodayModel(units: fixedTemperatureUnit(.fahrenheit))
        model.feelsLikeC = 20
        let slider = TodayConditionsCard.shownTemperature(of: model, in: .fahrenheit)
        #expect(slider.wrappedValue == 68)

        slider.wrappedValue = 69

        #expect(model.feelsLikeC == (69.0 - 32) * 5 / 9, "\(model.feelsLikeC)")
        #expect(TodayConditionsCard.summary(
            feelsLikeC: model.feelsLikeC,
            isRainy: false,
            palette: .balanced,
            unit: .fahrenheit
        )
            == "Dressing for 69° · mixed colors")
        #expect(TemperatureUnit.fahrenheit.format(model.feelsLikeC) == "69°")
        for shown in 14 ... 104 {
            slider.wrappedValue = Double(shown)
            #expect(TemperatureUnit.fahrenheit.degrees(model.feelsLikeC) == shown)
        }
    }

    /// Back on the forecast's number in °F, the slider is on the forecast again, and the outfit is dressed for the
    /// rest of the day as it is in Celsius.
    @Test func inFahrenheitTheForecastsNumberBringsBackTheDaysRange() async {
        let forecast = DayForecast(feelsLikeNowC: 18, feelsLikeMinC: 12, feelsLikeMaxC: 24, precipitationChance: 0)
        let model = makeTodayModel(
            weather: FakeWeather(result: .success(forecast)),
            units: fixedTemperatureUnit(.fahrenheit)
        )
        await model.loadWeather()
        let slider = TodayConditionsCard.shownTemperature(of: model, in: .fahrenheit)
        #expect(Int(slider.wrappedValue.rounded()) == 64)
        #expect(model.context().weather.dayRange == 12 ... 24)

        slider.wrappedValue = 70
        #expect(model.context().weather.dayRange == nil)
        slider.wrappedValue = 64

        #expect(model.feelsLikeC == 18)
        #expect(model.context().weather.dayRange == 12 ... 24)
    }

    /// The card and the line under it name the same degree: 18.4°C is 65°F, but outfits are dressed for 18°C, which is
    /// 64°F (Codex, 2026-12-08: the card said "feels 65°" over "Dressing for 64°", and the card's 65° picked on the
    /// slider lost the day's range).
    @Test func inFahrenheitTheWeatherCardNamesTheDegreeTodayDressesFor() async {
        let forecast = DayForecast(feelsLikeNowC: 18.4, feelsLikeMinC: 12, feelsLikeMaxC: 24, precipitationChance: 0)
        let model = makeTodayModel(
            weather: FakeWeather(result: .success(forecast)),
            units: fixedTemperatureUnit(.fahrenheit)
        )
        await model.loadWeather()

        #expect(WeatherCard.headline(for: model.weather, unit: .fahrenheit) == "Feels 64° now")
        #expect(TodayConditionsCard.summary(
            feelsLikeC: model.feelsLikeC, isRainy: false, palette: .balanced, unit: .fahrenheit
        ) == "Dressing for 64° · mixed colors")
        TodayConditionsCard.shownTemperature(of: model, in: .fahrenheit).wrappedValue = 64
        #expect(model.context().weather.dayRange == 12 ... 24)

        #expect(WeatherCard.headline(for: model.weather, unit: .celsius) == "Feels 18° now")
        let withAir = DayForecast(
            feelsLikeNowC: 18.4, feelsLikeMinC: 12, feelsLikeMaxC: 24, precipitationChance: 0, airNowC: 19.6
        )
        #expect(WeatherCard.headline(for: .loaded(withAir), unit: .fahrenheit) == "67° now · feels 64°")
    }

    @Test func inCelsiusTheSliderStillSetsWholeDegrees() {
        let model = makeTodayModel(units: fixedTemperatureUnit(.celsius))
        model.feelsLikeC = 20
        let slider = TodayConditionsCard.shownTemperature(of: model, in: .celsius)
        #expect(slider.wrappedValue == 20)

        slider.wrappedValue = 21

        #expect(model.feelsLikeC == 21)
    }

    // MARK: The setting

    /// Someone who never picked follows the phone, also when its unit changes while FitMe is in the background.
    @Test func withoutAPickAChangeOnThePhoneIsFollowed() {
        let model = TemperatureUnitModel(store: TemperatureUnitBox(), locale: Locale(identifier: "en_US"))
        model.followPhone(Locale(identifier: "he_IL"))
        #expect(model.unit == .celsius)
        model.followPhone(Locale(identifier: "en_US"))
        #expect(model.unit == .fahrenheit)
    }

    @Test func aPickIsKeptWhateverThePhoneSays() {
        let model = TemperatureUnitModel(store: TemperatureUnitBox(), locale: Locale(identifier: "he_IL"))
        model.choose(.celsius)
        model.followPhone(Locale(identifier: "en_US"))
        #expect(model.unit == .celsius)
        let picked = TemperatureUnitModel(store: TemperatureUnitBox(.fahrenheit), locale: Locale(identifier: "en_US"))
        picked.followPhone(Locale(identifier: "he_IL"))
        #expect(picked.unit == .fahrenheit)
    }

    @Test(arguments: [("en_US", TemperatureUnit.fahrenheit), ("he_IL", .celsius), ("en_GB", .celsius)])
    func withNothingPickedThePhonesRegionDecides(locale: String, unit: TemperatureUnit) {
        let model = TemperatureUnitModel(store: TemperatureUnitBox(), locale: Locale(identifier: locale))
        #expect(model.unit == unit)
    }

    @Test func aPickWinsOverTheRegionAndIsKept() {
        let suite = "TemperatureUnitTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsTemperatureUnit(suiteName: suite)
        let american = Locale(identifier: "en_US")

        let model = TemperatureUnitModel(store: store, locale: american)
        #expect(store.read() == nil)
        model.choose(.celsius)

        #expect(model.unit == .celsius)
        #expect(TemperatureUnitModel(store: store, locale: american).unit == .celsius)
        #expect(TemperatureUnitModel(store: UserDefaultsTemperatureUnit(suiteName: suite), locale: american).unit
            == .celsius)
    }

    // MARK: What screens show

    private static let forecast = DayForecast(
        feelsLikeNowC: -2, feelsLikeMinC: 12, feelsLikeMaxC: 19, precipitationChance: 0.4, airNowC: 1
    )

    @Test func theWeatherCardFollowsTheSetting() {
        let noAir = DayForecast(feelsLikeNowC: -2, feelsLikeMinC: 12, feelsLikeMaxC: 19, precipitationChance: 0.4)

        #expect(WeatherCard.headline(for: .loaded(Self.forecast), unit: .fahrenheit) == "34° now · feels 28°")
        #expect(WeatherCard.headline(for: .loaded(noAir), unit: .fahrenheit) == "Feels 28° now")
        #expect(WeatherCard.detail(for: .loaded(Self.forecast), unit: .fahrenheit)
            == "Feels 54–66° rest of today · 40% chance of rain")

        #expect(WeatherCard.headline(for: .loaded(Self.forecast), unit: .celsius) == "1° now · feels -2°")
        #expect(WeatherCard.headline(for: .loaded(noAir), unit: .celsius) == "Feels -2° now")
        #expect(WeatherCard.detail(for: .loaded(Self.forecast), unit: .celsius)
            == "Feels 12–19° rest of today · 40% chance of rain")
    }

    @Test func todaysConditionsFollowTheSetting() {
        #expect(TodayConditionsCard.summary(feelsLikeC: 18, isRainy: true, palette: .balanced, unit: .fahrenheit)
            == "Dressing for 64° · rain · mixed colors")
        #expect(TodayConditionsCard.summary(feelsLikeC: 18, isRainy: true, palette: .balanced, unit: .celsius)
            == "Dressing for 18° · rain · mixed colors")
        // The slider holds Celsius; VoiceOver says what's shown, with the scale's name.
        #expect(TodayConditionsCard.spokenTemperature(feelsLikeC: 18, unit: .fahrenheit) == "64 degrees Fahrenheit")
        #expect(TodayConditionsCard.spokenTemperature(feelsLikeC: 18, unit: .celsius) == "18 degrees Celsius")
        #expect(TodayModel.feelNote(feelsLikeC: 15, feel: .runsCold, unit: .fahrenheit)
            == "Dressed for 54° · you feel the cold")
    }

    @Test func theColdNoteFollowsTheSetting() {
        let item = Item(id: "t", name: "Tee", category: .top, colors: [], formality: 2, warmth: 1)
        let outfit = Outfit(items: [item])
        let tooCold = ScoredOutfit(
            outfit: outfit,
            breakdown: OutfitScorer().score(outfit, context: OutfitContext(occasion: .casual)),
            isWarmEnough: false
        )
        #expect(TodayModel.coldNote(for: [tooCold], coolestC: -4.6, unit: .fahrenheit)
            == "Nothing in your closet is warm enough for 24°. A winter coat would cover it; "
            + "these are the warmest you have.")
    }

    /// Both temperatures are converted from Celsius: dressed for 18°C reads 64°F.
    @Test(arguments: [
        (TemperatureFeel.runsCold, "At 59°, FitMe dresses you for 54°: a layer more than most people."),
        (.runsWarm, "At 59°, FitMe dresses you for 64°: a layer less than most people."),
        (.runsVeryCold, "At 59°, FitMe dresses you for 48°: a coat sooner, and an extra layer."),
    ])
    func settingsExampleFollowsTheSetting(feel: TemperatureFeel, example: String) {
        #expect(feel.example(in: .fahrenheit) == example)
    }

    @Test func aTripDayFollowsTheSetting() {
        let day = DailyWeather(feelsLikeMinC: 12, feelsLikeMaxC: 19, precipitationChance: 0.4, source: .forecast)
        let dry = DailyWeather(feelsLikeMinC: 12, feelsLikeMaxC: 19, precipitationChance: 0, source: .forecast)

        #expect(day.summary(in: .fahrenheit) == "54–66° · 40% rain")
        #expect(dry.summary(in: .fahrenheit) == "54–66°")
        #expect(day.summary(in: .celsius) == "12–19° · 40% rain")
    }

    @Test func aGapExampleFollowsTheSetting() throws {
        let gap = try #require(ClosetAnalyzer().analyze(Array(PreviewData.items.prefix(4))).gaps.first)
        let example = try #require(gap.examples.first)
        let celsius = example.context.weather.feelsLikeC

        #expect(GapExampleCard.temperature(of: example, unit: .celsius) == "around \(Int(celsius.rounded()))°")
        #expect(GapExampleCard.temperature(of: example, unit: .fahrenheit)
            == "around \(Int((celsius * 9 / 5 + 32).rounded()))°")
    }

    /// Settings can change the scale while Today is open: what Today says follows at once, and so does what the
    /// stylist is told.
    @Test func todayFollowsAChangeWithoutARelaunch() async throws {
        let layers: Set<ItemCategory> = [.outerwear, .midLayer]
        let noLayers = try DemoCloset.items().filter { !layers.contains($0.category) }
        let units = TemperatureUnitModel(store: TemperatureUnitBox(), locale: Locale(identifier: "he_IL"))
        let stylist = UnitRecordingStylist()
        let model = makeTodayModel(stylist: stylist, units: units)
        model.feelsLikeC = 9
        let feelsTheCold = StyleProfile(temperatureFeel: .runsVeryCold)
        await model.refresh(closet: noLayers, profile: feelsTheCold)
        #expect(model.coldNote(profile: feelsTheCold)?.contains("warm enough for 3°.") == true)

        units.choose(.fahrenheit)

        #expect(model.units.unit == .fahrenheit)
        #expect(model.coldNote(profile: feelsTheCold)?.contains("warm enough for 37°.") == true)
        await model.askStylist(closet: noLayers, profile: feelsTheCold)
        #expect(stylist.units == [.fahrenheit])
    }

    // MARK: What Claude is told

    @Test func inCelsiusThePromptsAreAsBefore() async throws {
        for prompt in try await Self.prompts(.celsius) {
            #expect(!prompt.contains("Fahrenheit"))
            #expect(!prompt.contains("°F"))
        }
    }

    /// The same line in all three, and nothing else changes: the numbers stay Celsius.
    @Test func inFahrenheitEachPromptGainsOneLine() async throws {
        let note = try #require(TemperatureUnit.fahrenheit.stylistNote)
        let celsius = try await Self.prompts(.celsius)
        let fahrenheit = try await Self.prompts(.fahrenheit)

        #expect(fahrenheit.count == 3)
        for (inF, inC) in zip(fahrenheit, celsius) {
            #expect(inF.components(separatedBy: "\n").filter { $0 == note }.count == 1)
            #expect(inF.replacingOccurrences(of: "\n" + note, with: "") == inC)
        }
        #expect(note.contains("Celsius"))
        #expect(note.contains("°F"))
    }

    /// The chat's brief is built when a message is sent; the model passes on the scale it was given then, not one
    /// from when the chat opened.
    @Test func theChatSendsTheScaleOfEachMessage() async throws {
        let container = try Persistence.makeInMemoryContainer()
        let stylist = HeldStylistChat()
        let model = ChatModel(
            context: container.mainContext,
            stylist: stylist,
            consent: AIConsentModel(store: ConsentBox(.allowed, chat: .allowed))
        )
        let units = fixedTemperatureUnit(.celsius)
        let brief = {
            ChatBrief(
                closet: [], preferences: StylePreferences(), temperatureFeel: .average,
                temperatureUnit: units.unit, weather: nil, today: Date(timeIntervalSince1970: 1_790_000_000)
            )
        }

        await model.send("Dinner?", photos: [], brief: brief())
        units.choose(.fahrenheit)
        await model.send("And at 68°?", photos: [], brief: brief())

        #expect(stylist.calls.map(\.brief.temperatureUnit) == [.celsius, .fahrenheit])
    }

    /// Today's stylist picks, the bag check and the chat, in that order.
    private static func prompts(_ unit: TemperatureUnit) async throws -> [String] {
        let closet = try DemoCloset.items()
        let context = OutfitContext(
            occasion: .casual,
            weather: Weather(feelsLikeC: 14.6, precipitationChance: 0.7, dayRange: 8 ... 21),
            profile: StyleProfile(temperatureFeel: .runsCold),
            palette: .neutral
        )
        let candidates = OutfitGenerator().suggest(from: closet, context: context, limit: 3)
        let details = await TripPlanner().pack(TripFixtures.trip(), closet: closet, profile: StyleProfile())
        let brief = ChatBrief(
            closet: closet, preferences: StylePreferences(), temperatureFeel: .runsWarm, temperatureUnit: unit,
            weather: Weather(feelsLikeC: 9, precipitationChance: 0.8, dayRange: 7 ... 16),
            today: Date(timeIntervalSince1970: 1_790_000_000)
        )
        return [
            ClaudeStylist.brief(candidates: candidates, context: context, unit: unit),
            ClaudeCapsuleReviewer.brief(details, labels: .init(details: details, closet: closet), unit: unit),
            ClaudeStylistChat.system(brief: brief, closet: NumberedCloset(closet)),
        ]
    }
}

/// Records the scale each request for picks was made in.
private final class UnitRecordingStylist: OutfitStylist, @unchecked Sendable {
    // Unchecked: the test awaits each request before reading.
    private(set) var units: [TemperatureUnit] = []

    func pick(
        from candidates: [ScoredOutfit],
        context _: OutfitContext,
        unit: TemperatureUnit
    ) async throws -> [StylistPick] {
        units.append(unit)
        return candidates.prefix(1).map { StylistPick(outfit: $0, reason: "Works.") }
    }
}
