import FitEngine
import SwiftData
import SwiftUI

/// "How do you feel the cold?": five choices from always cold to always warm, with what each one changes. Saved in the
/// style profile, so Today, trips and swaps all dress for the day as this person feels it.
struct TemperatureFeelSection: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(TemperatureUnitModel.self) private var temperatureUnit
    @Query private var profiles: [StyleProfileRecord]

    private var feel: TemperatureFeel {
        profiles.first?.profile.temperatureFeel ?? .average
    }

    var body: some View {
        Section {
            unitPicker
            VStack(alignment: .leading, spacing: 14) {
                Text("How do you usually feel the cold?")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 0) {
                    ForEach(TemperatureFeel.allCases, id: \.self) { option in
                        choice(option)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(feel.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text(feel.example(in: temperatureUnit.unit))
                        .font(.callout)
                        .foregroundStyle(Theme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .animation(.default, value: feel)
            }
            .padding(.vertical, 6)
        } header: {
            Text("Temperature")
        } footer: {
            Text("Everyone feels the same day differently. FitMe uses this for Today, trips and swaps.")
        }
    }

    /// Every temperature FitMe shows follows this; what's sent to Claude and stored stays in Celsius.
    private var unitPicker: some View {
        HStack {
            Text("Show temperatures in")
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            Picker("Show temperatures in", selection: Binding(
                get: { temperatureUnit.unit },
                set: { temperatureUnit.choose($0) }
            )) {
                ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                    Text(unit.symbol).accessibilityLabel(unit.name).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    private func choice(_ option: TemperatureFeel) -> some View {
        let isOn = option == feel
        return Button {
            FeedbackRecorder(context: modelContext).setTemperatureFeel(option)
        } label: {
            Image(systemName: option.symbol)
                .font(.title3)
                .frame(width: 48, height: 48)
                .foregroundStyle(isOn ? Theme.canvas : Theme.inkMuted)
                .background(isOn ? Theme.terracotta : Theme.inkMuted.opacity(0.1), in: .circle)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(option.title)
        .accessibilityHint(option.example(in: temperatureUnit.unit))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
