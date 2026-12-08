import Foundation
@testable import FitMe

/// The temperature pick in memory; nil until something picks.
final class TemperatureUnitBox: TemperatureUnitStoring, @unchecked Sendable {
    // Unchecked: tests touch it from one task at a time.
    var value: TemperatureUnit?

    init(_ value: TemperatureUnit? = nil) {
        self.value = value
    }

    func read() -> TemperatureUnit? {
        value
    }

    func write(_ unit: TemperatureUnit) {
        value = unit
    }
}

/// A model showing `unit`, whatever the test machine's region.
@MainActor
func fixedTemperatureUnit(_ unit: TemperatureUnit) -> TemperatureUnitModel {
    TemperatureUnitModel(store: TemperatureUnitBox(unit), locale: Locale(identifier: "en_US"))
}
