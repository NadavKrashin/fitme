import Foundation
import Observation

/// The scale the user reads temperatures in. Only what's shown changes: the engine, the weather, stored trips and
/// the numbers sent to Claude stay in Celsius.
enum TemperatureUnit: String, CaseIterable, Sendable {
    case celsius
    case fahrenheit

    /// The phone's choice for weather (the region, or the unit set in the phone's own settings), for someone who
    /// hasn't picked one in FitMe.
    static func preferred(by locale: Locale) -> TemperatureUnit {
        UnitTemperature(forLocale: locale, usage: .weather) == .fahrenheit ? .fahrenheit : .celsius
    }

    /// A temperature kept in Celsius, in this scale, to the nearest degree.
    func degrees(_ celsius: Double) -> Int {
        Int(value(celsius).rounded())
    }

    /// A temperature kept in Celsius, in this scale, unrounded: where a control showing this scale stands.
    func value(_ celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }

    /// A value picked on a control in this scale, back in Celsius: the whole degree when one shows as what was
    /// picked (64°F is 18°C), so a forecast's 18° picked again in °F is the forecast's again, as it is in Celsius;
    /// otherwise the exact value (69°F is 20.56°C), which every display rounds back to what was picked. Rounding
    /// every pick to a whole Celsius degree would skip °F values: 68, 70, 72, 73.
    func celsius(forShown shown: Double) -> Double {
        let exact = switch self {
        case .celsius: shown
        case .fahrenheit: (shown - 32) * 5 / 9
        }
        let whole = exact.rounded()
        return degrees(whole) == Int(shown.rounded()) ? whole : exact
    }

    /// A Celsius range in this scale, for a control that moves one shown degree at a time.
    func range(_ celsius: ClosedRange<Double>) -> ClosedRange<Double> {
        value(celsius.lowerBound) ... value(celsius.upperBound)
    }

    /// "18°": the scale isn't named, as in the Weather app.
    func format(_ celsius: Double) -> String {
        "\(degrees(celsius))°"
    }

    /// "12–19°". Both ends are converted, then rounded, so a range reads the same as its ends shown alone.
    func formatRange(from low: Double, to high: Double) -> String {
        "\(degrees(low))–\(degrees(high))°"
    }

    /// What VoiceOver says after the number: "18 degrees Celsius".
    var name: String {
        switch self {
        case .celsius: "Celsius"
        case .fahrenheit: "Fahrenheit"
        }
    }

    var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    /// For Claude, which is given Celsius whatever the setting: what it writes back is read on screens that show
    /// Fahrenheit. The chat, Today's stylist picks and the bag check all add this line. Nil in Celsius, so those
    /// prompts stay as they were.
    var stylistNote: String? {
        switch self {
        case .celsius:
            nil
        case .fahrenheit:
            "The user reads temperatures in Fahrenheit. The temperatures given here are in Celsius: write any "
                + "temperature in your answer (a reason, a verdict or a suggested change) in °F, and take a "
                + "temperature the user writes without a scale, like 68°, as °F."
        }
    }
}

/// The user's pick; nil until they make one.
protocol TemperatureUnitStoring: Sendable {
    func read() -> TemperatureUnit?
    func write(_ unit: TemperatureUnit)
}

/// The pick in UserDefaults (the standard suite unless a test passes its own): a display preference, not closet data.
struct UserDefaultsTemperatureUnit: TemperatureUnitStoring {
    static let key = "temperatureUnit"
    var suiteName: String?

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func read() -> TemperatureUnit? {
        defaults.string(forKey: Self.key).flatMap(TemperatureUnit.init(rawValue:))
    }

    func write(_ unit: TemperatureUnit) {
        defaults.set(unit.rawValue, forKey: Self.key)
    }
}

/// The scale every screen shows, changeable in Settings. Screens read it from here, not from a value taken at
/// launch, so a change shows at once.
@MainActor
@Observable
final class TemperatureUnitModel {
    private(set) var unit: TemperatureUnit
    private let store: any TemperatureUnitStoring

    /// Without a pick, the phone's choice: it can change with the phone's settings until the user picks in FitMe.
    init(store: any TemperatureUnitStoring, locale: Locale) {
        self.store = store
        unit = store.read() ?? .preferred(by: locale)
    }

    /// The app is in front again: without a pick, take up a unit changed in the phone's settings meanwhile. A pick
    /// made in FitMe always stays.
    func followPhone(_ locale: Locale) {
        guard store.read() == nil else { return }
        unit = .preferred(by: locale)
    }

    func choose(_ unit: TemperatureUnit) {
        self.unit = unit
        store.write(unit)
    }
}
