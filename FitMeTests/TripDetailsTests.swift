import FitEngine
import Foundation
import Testing
@testable import FitMe

struct TripDetailsTests {
    private let calendar = TripFixtures.calendar

    @Test func oneDayPerNightPlusTheDayHome() {
        let details = TripFixtures.trip(nights: 4)
        #expect(details.days.count == 5)
        // Kept at noon on their dates.
        #expect(details.days.first?.date == TripFixtures.day(1).addingTimeInterval(12 * 3600))
        #expect(details.endDate == TripFixtures.day(5).addingTimeInterval(12 * 3600))
    }

    @Test func travelDaysAreTheFirstTheLastAndEachMove() {
        let details = TripFixtures.trip(nights: 2, stops: [TripFixtures.lisbon, TripFixtures.porto])
        #expect(details.days.map(\.occasions) == [[.travel], [.casual], [.travel], [.casual], [.travel]])
        #expect(details.days.indices.map { details.stop(forDay: $0)?.place.name } == [
            "Lisbon", "Lisbon", "Porto", "Porto", "Porto",
        ])
    }

    @Test func relayingOutKeepsPlansButNotAnotherCitysWeather() {
        var details = TripFixtures.trip(nights: 2, stops: [TripFixtures.lisbon, TripFixtures.porto])
        details.days[1].occasions = [.formal]
        details.stops.remove(at: 1)

        let relaidOut = details.laidOut(calendar: calendar)

        #expect(relaidOut.days.count == 3)
        #expect(relaidOut.days[1].occasions == [.formal])
        #expect(relaidOut.days[1].weather == FakeTripWeather().day, "same stop, same date: weather kept")

        details.startDate = TripFixtures.day(10)
        #expect(details.laidOut(calendar: calendar).days.allSatisfy { $0.weather == .unknown }, "new dates")
    }

    static func calendar(in zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    static let home = calendar(in: "Asia/Jerusalem")
    static let milan = calendar(in: "Europe/Rome")

    /// Nadav planned Milan at home for December 3 to 6 and opened it in Milan, an hour behind: every day showed one
    /// early, and on day 2 "Today in Milan" showed day 3's outfit (2026-12-04).
    @Test func aTripPlannedAtHomeKeepsItsDatesAbroad() throws {
        let start = try #require(Self.home.date(from: DateComponents(year: 2026, month: 12, day: 3)))
        var details = TripDetails(startDate: start, stops: [TripStop(place: TripFixtures.lisbon, nights: 3)])
            .laidOut(calendar: Self.home)
        for index in details.days.indices {
            details.days[index].weather = FakeTripWeather().day
        }

        #expect(details.days.map { Self.milan.component(.day, from: $0.date) } == [3, 4, 5, 6])
        let secondMorning = try #require(
            Self.milan.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))
        )
        #expect(details.dayIndex(of: secondMorning, calendar: Self.milan) == 1)
        // "Wear this" opens on the day itself, not before.
        #expect(details.hasBegun(day: 1, now: secondMorning, calendar: Self.milan))
        #expect(!details.hasBegun(day: 2, now: secondMorning, calendar: Self.milan))

        // Laid out again in Milan, after an edit: the same dates, and the weather kept.
        let relaidOut = details.laidOut(calendar: Self.milan)
        #expect(relaidOut.days.map { Self.milan.component(.day, from: $0.date) } == [3, 4, 5, 6])
        #expect(relaidOut.days.allSatisfy { $0.weather == FakeTripWeather().day })
    }

    /// Edited in New York, a trip planned at home keeps its dates where it was planned: read later in Tokyo, it's
    /// still December 3 to 6 (Codex review, 2026-12-04).
    @Test func aTripEditedAbroadKeepsItsDatesElsewhere() throws {
        let newYork = Self.calendar(in: "America/New_York"), tokyo = Self.calendar(in: "Asia/Tokyo")
        let start = try #require(Self.home.date(from: DateComponents(year: 2026, month: 12, day: 3)))
        var details = TripDetails(startDate: start, stops: [TripStop(place: TripFixtures.lisbon, nights: 3)])
            .laidOut(calendar: Self.home)
        details.stops[0].place = TripFixtures.porto

        let edited = details.laidOut(calendar: newYork)

        #expect(edited.days.map { tokyo.component(.day, from: $0.date) } == [3, 4, 5, 6])
    }

    /// "Wear this" on the day itself logs the moment it's tapped: the day is kept at noon, and a morning wear
    /// stamped at noon would be in the future. A day caught up on later is logged on its date.
    @Test func aWearIsLoggedWhenItHappens() throws {
        let start = try #require(Self.milan.date(from: DateComponents(year: 2026, month: 12, day: 3)))
        let details = TripDetails(startDate: start, stops: [TripStop(place: TripFixtures.lisbon, nights: 3)])
            .laidOut(calendar: Self.milan)
        let secondMorning = try #require(
            Self.milan.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9))
        )

        #expect(details.wearDate(forDay: 1, now: secondMorning, calendar: Self.milan) == secondMorning)
        #expect(details.wearDate(forDay: 0, now: secondMorning, calendar: Self.milan) == details.days[0].date)
    }

    /// A plan the bag can't dress isn't blamed on the closet (Codex review, 2026-12-03).
    @Test func uncoveredPlansSayWhetherTheClosetOrTheBagIsShort() {
        var details = TripFixtures.trip(nights: 2)
        details.outfits = [
            PlannedOutfit(dayIndex: 0, occasion: .travel, itemIDs: []),
            PlannedOutfit(dayIndex: 1, occasion: .casual, itemIDs: [], needsUnpackedPieces: true),
            PlannedOutfit(dayIndex: 2, occasion: .casual, itemIDs: [], needsUnpackedPieces: true),
        ]

        #expect(details.uncoveredNotes(now: TripFixtures.now) == [
            "1 plan needs something your closet doesn't have",
            "2 plans need pieces left at home. Add them to the bag, or bring fewer shoes or jackets.",
        ])
        // During the trip home is out of reach: the way out is a piece he has with him.
        let onDayTwo = TripFixtures.day(2).addingTimeInterval(12 * 3600)
        #expect(details.uncoveredNotes(now: onDayTwo) == [
            "1 plan needs something your closet doesn't have",
            "2 plans have nothing from your bag. Add a piece you have with you.",
        ])
        details.outfits[2].needsUnpackedPieces = false
        #expect(details.uncoveredNotes(now: onDayTwo)
            .last == "1 plan has nothing from your bag. Add a piece you have with you.")
    }

    @Test func phaseFollowsTheDates() {
        let details = TripFixtures.trip(nights: 2)
        #expect(details.phase(now: TripFixtures.now, calendar: calendar) == .upcoming)
        #expect(details.phase(now: TripFixtures.day(2), calendar: calendar) == .ongoing)
        #expect(details.phase(now: TripFixtures.day(4), calendar: calendar) == .finished)
        #expect(details.dayIndex(of: TripFixtures.day(2), calendar: calendar) == 1)
    }

    @Test func namesFromStops() {
        #expect(TripFixtures.trip(stops: [TripFixtures.lisbon]).name == "Lisbon")
        #expect(TripFixtures.trip(stops: [TripFixtures.lisbon, TripFixtures.porto]).name == "Lisbon & Porto")
        let three = [TripFixtures.lisbon, TripFixtures.porto, TripFixtures.lisbon]
        #expect(TripFixtures.trip(stops: three).name == "Lisbon, Porto +1")
    }

    @Test func plannedDayNumbersCountFromOne() {
        var details = TripFixtures.trip()
        details.outfits = [
            PlannedOutfit(dayIndex: 2, occasion: .casual, itemIDs: ["t01", "b01"]),
            PlannedOutfit(dayIndex: 0, occasion: .travel, itemIDs: ["t02", "b01"]),
            PlannedOutfit(dayIndex: 2, occasion: .date, itemIDs: ["t03", "b01"]),
        ]
        #expect(details.plannedDayNumbers(wearing: "b01") == [1, 3])
        #expect(details.plannedDayNumbers(wearing: "t02") == [1])
        #expect(details.plannedDayNumbers(wearing: "s01").isEmpty)
    }

    @Test func survivesAStoreRoundTrip() {
        var details = TripFixtures.trip()
        details.packedItemIDs = ["t01"]
        details.mustPackItemIDs = ["t01"]
        details.checkedOff = ["t01", "Socks"]
        let record = TripRecord(details: details)
        #expect(record.details == details)
        #expect(record.endDate == details.endDate)
    }
}

struct TripStorageCompatibilityTests {
    /// Trips saved before `repeatsAPiece` existed must still load.
    @Test func plannedOutfitsFromBeforeRepeatFlagsDecode() throws {
        let json = #"{"dayIndex":2,"occasion":"casual","itemIDs":["t01","b01"]}"#
        let planned = try JSONDecoder().decode(PlannedOutfit.self, from: Data(json.utf8))
        #expect(planned == PlannedOutfit(dayIndex: 2, occasion: .casual, itemIDs: ["t01", "b01"]))
    }

    /// Trips saved before days were kept at noon have them at midnight where they were planned. Nadav's Milan
    /// trip, planned at home for December 3 to 6 and opened in Milan, must read December 3 to 6, and stay so once
    /// saved again and read back at home.
    @Test func tripsKeptAtMidnightReadOnTheirOwnDates() throws {
        let home = TripDetailsTests.home, milan = TripDetailsTests.milan
        let start = try #require(home.date(from: DateComponents(year: 2026, month: 12, day: 3)))
        var old = TripDetails(startDate: start, stops: [TripStop(place: TripFixtures.lisbon, nights: 3)])
        old.days = try (0 ..< 4).map { offset in
            try TripDayPlan(
                date: #require(home.date(byAdding: .day, value: offset, to: start)),
                stopID: old.stops[0].id,
                occasions: [.casual],
                weather: .unknown
            )
        }
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json["daysAtNoon"] = nil
        let saved = try JSONSerialization.data(withJSONObject: json)

        let inMilan = JSONDecoder()
        try inMilan.userInfo[#require(TripDetails.calendarKey)] = milan
        let read = try inMilan.decode(TripDetails.self, from: saved)

        #expect(milan.component(.day, from: read.startDate) == 3)
        #expect(read.days.map { milan.component(.day, from: $0.date) } == [3, 4, 5, 6])
        let secondMorning = try #require(milan.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10)))
        #expect(read.dayIndex(of: secondMorning, calendar: milan) == 1)

        let atHome = JSONDecoder()
        try atHome.userInfo[#require(TripDetails.calendarKey)] = home
        let back = try atHome.decode(TripDetails.self, from: JSONEncoder().encode(read))
        #expect(back.days.map { home.component(.day, from: $0.date) } == [3, 4, 5, 6])
    }

    /// An old day is rounded by the clock on the wall, not by elapsed time: on the day the clocks go back, 25 hours
    /// long, 11:40 is past the halfway point in time but still that day's morning (Codex review, 2026-12-04).
    @Test func oldDaysRoundByTheClockOnTheDayItChanges() throws {
        let milan = TripDetailsTests.milan
        let morning = try #require(milan.date(from: DateComponents(
            year: 2026,
            month: 10,
            day: 25,
            hour: 11,
            minute: 40
        )))
        let evening = try #require(milan.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 23)))

        #expect(milan.component(.day, from: TripDetails.dayKeptAtMidnight(morning, calendar: milan)) == 25)
        #expect(milan.component(.day, from: TripDetails.dayKeptAtMidnight(evening, calendar: milan)) == 26)
    }

    /// Trips saved before "bringing for sure" existed must still load, with nothing marked.
    @Test func tripsFromBeforeMustPackDecode() throws {
        var details = TripFixtures.trip()
        details.packedItemIDs = ["t01"]
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(details)) as? [String: Any])
        json["mustPackItemIDs"] = nil
        let old = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(TripDetails.self, from: old)

        #expect(decoded == details)
        #expect(decoded.mustPackItemIDs.isEmpty)
    }

    /// Trips saved before pieces could be added during the trip must still load, with nothing waiting or bought.
    @Test func tripsFromBeforeAddingDuringTheTripDecode() throws {
        var details = TripFixtures.trip()
        details.packedItemIDs = ["t01"]
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(details)) as? [String: Any])
        json["wearSoon"] = nil
        json["boughtOnTrip"] = nil
        let old = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(TripDetails.self, from: old)

        #expect(decoded == details)
        #expect(decoded.wearSoon.isEmpty)
        #expect(decoded.boughtOnTrip.isEmpty)
    }

    @Test func piecesAddedDuringTheTripSurviveAStoreRoundTrip() throws {
        var details = TripFixtures.trip()
        details.packedItemIDs = ["t01", "t02"]
        details.wearSoon = ["t02", "t01"]
        details.boughtOnTrip = ["t02"]

        let decoded = try JSONDecoder().decode(TripDetails.self, from: JSONEncoder().encode(details))

        #expect(decoded.wearSoon == ["t02", "t01"])
        #expect(decoded.boughtOnTrip == ["t02"])
    }

    /// Bought on the trip, not packed from home: coming home unworn doesn't make it costlier to pack next time.
    @Test func piecesBoughtOnTheTripDontCountAsPackedUnworn() {
        var details = TripFixtures.trip()
        details.packedItemIDs = ["t01", "t02", "t03"]
        details.boughtOnTrip = ["t03"]
        details.debrief = TripDebrief(wornItemIDs: ["t01"], completedAt: TripFixtures.now)

        #expect(details.packedUnwornItemIDs == ["t02"])
        #expect(TripPlanner.packedUnworn(from: [details]) == ["t02": 1])
    }

    @Test func aTooColdOutfitKeepsItsFlag() throws {
        var planned = PlannedOutfit(dayIndex: 0, occasion: .casual, itemIDs: ["t01", "b01"])
        planned.isTooCold = true
        let decoded = try JSONDecoder().decode(PlannedOutfit.self, from: JSONEncoder().encode(planned))
        #expect(decoded.isTooCold)
    }
}

@MainActor
struct TripCountWordingTests {
    @Test func countsReadInTheSingularToo() {
        #expect(TripDetails.counted(1, "outfit") == "1 outfit")
        #expect(TripDetails.counted(14, "outfit") == "14 outfits")
        #expect(TripDetails.counted(0, "piece") == "0 pieces")
    }

    @Test func aPiecesTagsStartWithACapital() throws {
        let item = try #require(try DemoCloset.items().first)
        let details = OutfitDetailView.details(of: item)
        #expect(details.first?.isUppercase == true, "\(details)")
    }
}
