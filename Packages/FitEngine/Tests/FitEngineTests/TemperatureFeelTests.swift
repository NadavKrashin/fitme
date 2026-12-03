import Foundation
import Testing
@testable import FitEngine

/// People feel the same day differently: someone who runs cold wants another layer, someone who runs warm one less.
struct TemperatureFeelTests {
    private let tee = makeItem("tee", .top, ["#7E7C78"], warmth: 1)
    private let hoodie = makeItem("hoodie", .midLayer, ["#8A9A80"], warmth: 3)
    private let jacket = makeItem("jacket", .outerwear, ["#3A3A3A"], warmth: 3)
    private let jeans = makeItem("jeans", .bottom, ["#2B2B2B"], warmth: 3)
    private let sneakers = makeItem("sneakers", .shoes, ["#F2F0EA"], warmth: 2)

    private func context(_ feelsLike: Double, _ feel: TemperatureFeel, occasion: Occasion = .casual) -> OutfitContext {
        OutfitContext(
            occasion: occasion,
            weather: Weather(feelsLikeC: feelsLike),
            date: Fixtures.startDate,
            profile: StyleProfile(temperatureFeel: feel)
        )
    }

    @Test(arguments: [
        (TemperatureFeel.runsVeryCold, -6.0), (.runsCold, -3), (.average, 0), (.runsWarm, 3), (.runsVeryWarm, 6),
    ])
    func dressesForTheDayAsYouFeelIt(feel: TemperatureFeel, shift: Double) {
        let weather = Weather(feelsLikeC: 15, dayRange: 10 ... 20)
        let felt = OutfitContext(occasion: .casual, weather: weather, profile: StyleProfile(temperatureFeel: feel))
            .dressingWeather
        #expect(felt.feelsLikeC == 15 + shift)
        #expect(felt.dayRange == (10 + shift) ... (20 + shift))
    }

    @Test func aWorkoutStillWarmsYouUpOnTop() {
        #expect(context(10, .runsCold, occasion: .sport).dressingWeather.feelsLikeC == 10 + 6 - 3)
    }

    /// At 15°, a tee and a hoodie are right for most people; someone who runs very cold wants a jacket too.
    @Test func runningColdAddsALayer() {
        let teeAndHoodie = Outfit(items: [tee, hoodie, jeans, sneakers])
        let withJacket = Outfit(items: [tee, hoodie, jacket, jeans, sneakers])

        #expect(Rules.isValid(teeAndHoodie, context: context(15, .average)))
        #expect(!Rules.isValid(withJacket, context: context(15, .average)))
        #expect(!Rules.isValid(teeAndHoodie, context: context(15, .runsVeryCold)))
        #expect(Rules.isValid(withJacket, context: context(15, .runsVeryCold)))
    }

    /// Shorts come out from about 20°; someone who runs warm wears them a few degrees sooner.
    @Test func runningWarmBringsShortsOutSooner() {
        let shorts = makeItem("shorts", .bottom, ["#C8B89A"], warmth: 1)
        #expect(!Rules.isEligible(shorts, for: context(18, .average)))
        #expect(Rules.isEligible(shorts, for: context(18, .runsWarm)))
    }

    @Test func tripsDressEveryDayAsYouFeelIt() throws {
        let days = Fixtures.days(2, weather: Weather(feelsLikeC: 12), occasions: [.casual])
        let plan = TripPlan(trip: days, laundryEveryNDays: nil, profile: StyleProfile(temperatureFeel: .runsVeryCold))
        let group = try #require(plan.groups.first)
        #expect(group.context.dressingWeather.feelsLikeC == 6)
    }

    /// Trip days share outfits when they fall in the same temperature band. The band is the one the person is
    /// dressed for: at 17° and 21°, someone who runs warm is dressed for 20° and 24°, which need different shoes.
    @Test func tripDaysAreGroupedByHowTheyFeel() {
        let days = [17.0, 21].enumerated().map { offset, feelsLike in
            TripDay(
                date: Fixtures.startDate.addingTimeInterval(Double(offset) * 86400),
                weather: Weather(feelsLikeC: feelsLike),
                occasions: [.casual]
            )
        }
        let average = TripPlan(trip: days, laundryEveryNDays: nil, profile: StyleProfile())
        let warm = TripPlan(trip: days, laundryEveryNDays: nil, profile: StyleProfile(temperatureFeel: .runsWarm))

        #expect(average.slots[0].group == average.slots[1].group)
        #expect(warm.slots[0].group != warm.slots[1].group)
    }

    /// 23° and 27° are different bands (a light jumper is fine at the first, not the second) even though both
    /// start at the same warmth; for someone who runs warm, 20° and 24° feel like them (Codex review, 2026-12-03).
    @Test func daysInDifferentBandsNeverShareAGroup() {
        let days = [20.0, 24].enumerated().map { offset, feelsLike in
            TripDay(
                date: Fixtures.startDate.addingTimeInterval(Double(offset) * 86400),
                weather: Weather(feelsLikeC: feelsLike),
                occasions: [.casual]
            )
        }
        let warm = TripPlan(trip: days, laundryEveryNDays: nil, profile: StyleProfile(temperatureFeel: .runsWarm))

        #expect(warm.slots[0].group != warm.slots[1].group)
    }

    @Test func profilesSavedBeforeTheSettingFeelAverage() throws {
        let json = Data(#"{"pairAffinity":{}}"#.utf8)
        #expect(try JSONDecoder().decode(StyleProfile.self, from: json).temperatureFeel == .average)
    }

    @Test func theSettingIsNotLearnedTaste() {
        #expect(StyleProfile(temperatureFeel: .runsCold).isEmpty, "isEmpty is about what FitMe learned")
        var profile = StyleProfile(temperatureFeel: .runsCold)
        profile.forgetLearned(asOf: Fixtures.startDate)
        #expect(profile.temperatureFeel == .runsCold)
    }
}
