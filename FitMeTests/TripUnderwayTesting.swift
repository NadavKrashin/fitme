import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// What the "during the trip" suites share: the demo closet, a store, the fixture trip packed from it, and days of
/// the trip to act on.
@MainActor
protocol TripUnderwayTesting {
    var closet: [Item] { get }
    var container: ModelContainer { get }
}

extension TripUnderwayTesting {
    /// Day 2 of the fixture trip (index 1), at noon UTC: the same date in any time zone the tests run in.
    var onDayTwo: Date {
        TripFixtures.day(2).addingTimeInterval(12 * 3600)
    }

    /// Day 3 (index 2).
    var onDayThree: Date {
        TripFixtures.day(3).addingTimeInterval(12 * 3600)
    }

    func model(
        trip: TripDetails = TripFixtures.trip(),
        packingFrom packable: [Item]? = nil,
        _ edit: (inout TripDetails) -> Void = { _ in },
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) async -> TripModel {
        var details = await TripPlanner().pack(trip, closet: packable ?? closet, profile: StyleProfile())
        edit(&details)
        let record = TripRecord(details: details)
        container.mainContext.insert(record)
        return TripModel(
            record: record,
            planner: TripPlanner(),
            reviewer: FakeCapsuleReviewer(),
            context: container.mainContext,
            save: save
        )
    }

    func unpacked(_ model: TripModel, _ category: ItemCategory = .top) throws -> Item {
        try #require(closet.first { $0.category == category && !model.details.packedItemIDs.contains($0.id) })
    }
}
