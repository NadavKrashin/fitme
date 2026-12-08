import SwiftUI

/// Today's weather above the suggestions, or what stands in the way of it. It never asks for the location by
/// itself: someone who hasn't answered gets "Use my location", and someone who refused gets the way to Settings.
struct WeatherCard: View {
    @Environment(\.openURL) private var openURL
    let state: TodayModel.WeatherState
    let unit: TemperatureUnit
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Theme.sageInk)
                .frame(width: 48, height: 48)
                .background(Theme.sage, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.headline(for: state, unit: unit))
                    .font(Theme.title(17))
                    .foregroundStyle(Theme.ink)
                Text(Self.detail(for: state, unit: unit))
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
                // Under the text, not beside it: beside, the button wrapped and squeezed the text to four lines.
                action.padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .card()
    }

    @ViewBuilder
    private var action: some View {
        switch state {
        case .failed:
            Button("Retry", action: onRetry).buttonStyle(.pill(.quiet))
        case .needsLocation:
            Button("Use my location", action: onRetry).buttonStyle(.pill(.quiet))
        case .locationOff:
            // Asking again would do nothing: once refused, only Settings can turn location on.
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }.buttonStyle(.pill(.quiet))
            }
        case .idle, .loading, .loaded:
            EmptyView()
        }
    }

    private var symbol: String {
        switch state {
        case let .loaded(forecast): forecast.precipitationChance >= 0.5 ? "cloud.rain" : "sun.max"
        case .failed, .locationOff: "location.slash"
        case .idle, .loading, .needsLocation: "cloud.sun"
        }
    }

    /// "1° now · feels -2°".
    static func headline(for state: TodayModel.WeatherState, unit: TemperatureUnit) -> String {
        switch state {
        case let .loaded(forecast):
            // The air temperature leads, as in the Weather app; the feels-like, which outfits are dressed for, follows.
            // That is the whole Celsius degree Today dresses for (`TodayModel.loadWeather`): 18.4°C converted unrounded
            // read 65°F over "Dressing for 64°".
            let feelsLike = unit.format(forecast.feelsLikeNowC.rounded())
            guard let air = forecast.airNowC else { return "Feels \(feelsLike) now" }
            return "\(unit.format(air)) now · feels \(feelsLike)"
        case .failed, .locationOff: return "No weather"
        case .needsLocation: return "Today's weather"
        case .idle, .loading: return "Checking the weather…"
        }
    }

    /// "Feels 12–19° rest of today · 40% chance of rain".
    static func detail(for state: TodayModel.WeatherState, unit: TemperatureUnit) -> String {
        switch state {
        case let .loaded(forecast):
            let range = unit.formatRange(from: forecast.feelsLikeMinC, to: forecast.feelsLikeMaxC)
            let rain = Int((forecast.precipitationChance * 100).rounded())
            return "Feels \(range) rest of today · \(rain)% chance of rain"
        case let .failed(message): return message
        case .locationOff: return WeatherError.locationDenied.userMessage
        case .needsLocation: return "Set the temperature below, or let FitMe use your approximate location."
        case .idle, .loading: return "Using your approximate location"
        }
    }
}
