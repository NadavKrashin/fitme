import FitEngine
import SwiftUI

/// Today's controls: the temperature to dress for (with what the user's own setting makes of it), rain, and the color
/// mood. One line until "Change" is tapped, so the first outfit isn't pushed off the screen by settings most days
/// don't need.
struct TodayConditionsCard: View {
    @Bindable var model: TodayModel
    let feel: TemperatureFeel
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.summary(feelsLikeC: model.feelsLikeC, isRainy: model.isRainy, palette: model.palette))
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Button(isOpen ? "Done" : "Change") {
                    withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.terracotta)
                .accessibilityLabel(isOpen ? "Done changing" : "Change temperature, rain and colors")
            }
            if isOpen {
                controls
            }
        }
        .card()
    }

    /// "Dressing for 18° · rain · mixed colors".
    static func summary(feelsLikeC: Double, isRainy: Bool, palette: Palette) -> String {
        "Dressing for \(Int(feelsLikeC))°" + (isRainy ? " · rain" : "") + " · \(palette.title.lowercased()) colors"
    }

    @ViewBuilder
    private var controls: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Feels like")
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
            Text("\(Int(model.feelsLikeC))°")
                .font(Theme.title(28))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            Spacer()
            Toggle(isOn: $model.isRainy) {
                Label("Rain", systemImage: "cloud.rain")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkMuted)
            }
            .fixedSize()
            .tint(Theme.terracotta)
        }
        Slider(value: $model.feelsLikeC, in: TodayModel.temperatureRange, step: 1)
            .tint(Theme.terracotta)
            .accessibilityLabel("Feels-like temperature")
        if let note = TodayModel.feelNote(feelsLikeC: model.feelsLikeC, feel: feel) {
            Label(note, systemImage: feel.symbol)
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
        }
        HStack(spacing: 8) {
            Text("Color")
                .font(.subheadline)
                .foregroundStyle(Theme.inkMuted)
            Spacer()
            ForEach(Palette.allCases, id: \.self) { palette in
                ChipButton(title: palette.title, isOn: model.palette == palette) {
                    model.palette = palette
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color mood")
    }
}
