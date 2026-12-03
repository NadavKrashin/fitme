import FitEngine
import Foundation
import Testing
@testable import FitMe

struct TripDetailsTests {
    private let calendar = TripFixtures.calendar

    @Test func oneDayPerNightPlusTheDayHome() {
        let details = TripFixtures.trip(nights: 4)
        #expect(details.days.count == 5)
        #expect(details.days.first?.date == TripFixtures.day(1))
        #expect(details.endDate == TripFixtures.day(5))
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

    /// A plan the bag can't dress isn't blamed on the closet (Codex review, 2026-12-03).
    @Test func uncoveredPlansSayWhetherTheClosetOrTheBagIsShort() {
        var details = TripFixtures.trip(nights: 2)
        details.outfits = [
            PlannedOutfit(dayIndex: 0, occasion: .travel, itemIDs: []),
            PlannedOutfit(dayIndex: 1, occasion: .casual, itemIDs: [], needsUnpackedPieces: true),
            PlannedOutfit(dayIndex: 2, occasion: .casual, itemIDs: [], needsUnpackedPieces: true),
        ]

        #expect(details.uncoveredNotes == [
            "1 plan needs something your closet doesn't have",
            "2 plans need pieces left at home. Add them to the bag, or bring fewer shoes or jackets.",
        ])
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
