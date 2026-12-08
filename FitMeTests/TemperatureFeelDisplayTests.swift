import FitEngine
import Testing
@testable import FitMe

/// What Settings says about each choice: a plain example at a familiar temperature.
@MainActor
struct TemperatureFeelDisplayTests {
    @Test(arguments: [
        (TemperatureFeel.runsVeryCold, "At 15°, FitMe dresses you for 9°: a coat sooner, and an extra layer."),
        (.runsCold, "At 15°, FitMe dresses you for 12°: a layer more than most people."),
        (.average, "At 15°, FitMe dresses you for 15°, just as the forecast says."),
        (.runsWarm, "At 15°, FitMe dresses you for 18°: a layer less than most people."),
        (.runsVeryWarm, "At 15°, FitMe dresses you for 21°: tees and shorts sooner."),
    ])
    func eachChoiceExplainsItself(feel: TemperatureFeel, example: String) {
        #expect(feel.example(in: .celsius) == example)
    }

    @Test func everyChoiceHasADistinctName() {
        #expect(Set(TemperatureFeel.allCases.map(\.title)).count == TemperatureFeel.allCases.count)
    }

    @Test func todaySaysWhatItDressesFor() {
        #expect(TodayModel
            .feelNote(feelsLikeC: 15, feel: .runsCold, unit: .celsius) == "Dressed for 12° · you feel the cold")
        #expect(TodayModel
            .feelNote(feelsLikeC: 15, feel: .runsVeryWarm, unit: .celsius) == "Dressed for 21° · you run warm")
        #expect(TodayModel.feelNote(feelsLikeC: 15, feel: .average, unit: .celsius) == nil)
    }
}
