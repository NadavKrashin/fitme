import FitEngine
import SwiftData
import SwiftUI

/// "How do you feel the cold?": five choices from always cold to always warm, with what each one changes. Saved in the
/// style profile, so Today, trips and swaps all dress for the day as this person feels it.
struct TemperatureFeelSection: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [StyleProfileRecord]

    private var feel: TemperatureFeel {
        profiles.first?.profile.temperatureFeel ?? .average
    }

    var body: some View {
        Section {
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
                    Text(feel.example)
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
        .accessibilityHint(option.example)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
