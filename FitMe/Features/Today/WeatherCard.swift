import SwiftUI

/// Today's weather above the suggestions, or what stands in the way of it. It never asks for the location by
/// itself: someone who hasn't answered gets "Use my location", and someone who refused gets the way to Settings.
struct WeatherCard: View {
    @Environment(\.openURL) private var openURL
    let state: TodayModel.WeatherState
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Theme.sageInk)
                .frame(width: 48, height: 48)
                .background(Theme.sage, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(Theme.title(17))
                    .foregroundStyle(Theme.ink)
                Text(detail)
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

    private var headline: String {
        switch state {
        case let .loaded(forecast):
            // The air temperature leads, as in the Weather app; the feels-like, which outfits are dressed for, follows.
            if let air = forecast.airNowC {
                "\(Int(air.rounded()))° now · feels \(Int(forecast.feelsLikeNowC.rounded()))°"
            } else {
                "Feels \(Int(forecast.feelsLikeNowC.rounded()))° now"
            }
        case .failed, .locationOff: "No weather"
        case .needsLocation: "Today's weather"
        case .idle, .loading: "Checking the weather…"
        }
    }

    private var detail: String {
        switch state {
        case let .loaded(forecast):
            let low = Int(forecast.feelsLikeMinC.rounded())
            let high = Int(forecast.feelsLikeMaxC.rounded())
            let rain = Int((forecast.precipitationChance * 100).rounded())
            return "Feels \(low)–\(high)° rest of today · \(rain)% chance of rain"
        case let .failed(message): return message
        case .locationOff: return WeatherError.locationDenied.userMessage
        case .needsLocation: return "Set the temperature below, or let FitMe use your approximate location."
        case .idle, .loading: return "Using your approximate location"
        }
    }
}
