import FitEngine
import SwiftUI

/// The taste someone states themselves: colors they love or avoid, the styles they lean to, and how they like their
/// clothes to fit.
struct StylePreferencesEditor: View {
    @Binding var preferences: StylePreferences
    /// How many pieces in the closet each color applies to, shown on its chip. Empty before there's a closet.
    var pieceCounts: [ColorFamily: Int] = [:]
    /// How many pieces are tagged each way, shown on the fit chips. Nil before there's a closet.
    var fitCounts: StyleSummary.FitCounts?
    /// The list a tap on a color adds to or takes from. Chosen in plain sight: a tap that meant "love" once and
    /// "avoid" twice had to be read about to be found.
    @State private var marking = ColorOpinion.loved

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            group(
                "Colors",
                note: Self.colorNote(marking, showsCounts: !pieceCounts.isEmpty)
            ) {
                Picker("Marking colors as", selection: $marking) {
                    Text("Colors I love").tag(ColorOpinion.loved)
                    Text("Colors I avoid").tag(ColorOpinion.avoided)
                }
                .pickerStyle(.segmented)
                .padding(.bottom, 4)
                FlowLayout(spacing: 8) {
                    ForEach(ColorFamily.allCases, id: \.self) { family in
                        ColorOpinionChip(
                            family: family,
                            opinion: preferences.opinion(of: family),
                            pieceCount: pieceCounts[family, default: 0]
                        ) {
                            preferences.set(
                                Self.opinion(after: marking, on: preferences.opinion(of: family)),
                                for: family
                            )
                        }
                    }
                }
            }
            group("Styles", note: "Up to \(StylePreferences.maxStyles) you lean to.") {
                FlowLayout(spacing: 8) {
                    ForEach(StylePreferences.styleChoices, id: \.self) { style in
                        ChipButton(title: style.title, isOn: preferences.styles.contains(style)) {
                            preferences.toggle(style)
                        }
                    }
                }
            }
            group(
                "Fit",
                note: "How you like your clothes to sit. A leaning, not a rule: outfits cut that way come first."
                    + (fitCounts == nil ? "" : " The number is how many of your pieces are tagged that way.")
            ) {
                FlowLayout(spacing: 8) {
                    ForEach(FitLeaning.allCases, id: \.self) { leaning in
                        ChipButton(
                            title: Self.title(of: leaning, counts: fitCounts),
                            isOn: preferences.fit == leaning
                        ) {
                            preferences.toggle(leaning)
                        }
                    }
                }
            }
        }
    }

    /// What a tap does to a color while one list is being filled: it joins that list, or leaves it if it was on it.
    /// A color on the other list moves over.
    static func opinion(after marking: ColorOpinion, on current: ColorOpinion) -> ColorOpinion {
        current == marking ? .fine : marking
    }

    static func colorNote(_ marking: ColorOpinion, showsCounts: Bool) -> String {
        (marking == .avoided ? "Tap the colors you avoid." : "Tap the colors you love to wear.")
            + " Tap one again to take it off."
            + (showsCounts ? " The number is how many of your pieces it applies to." : "")
    }

    /// "Relaxed", or "Relaxed · 6" with the closet's count.
    static func title(of leaning: FitLeaning, counts: StyleSummary.FitCounts?) -> String {
        counts.map { "\(leaning.title) · \($0.count(for: leaning))" } ?? leaning.title
    }

    private func group(_ title: String, note: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
            Text(note)
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
            content()
        }
    }
}

/// A color and what the user thinks of it: plain, loved (filled, with a heart) or avoided (struck through).
private struct ColorOpinionChip: View {
    let family: ColorFamily
    let opinion: ColorOpinion
    let pieceCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(family.swatch)
                    .frame(width: 16, height: 16)
                    .overlay { Circle().strokeBorder(Theme.line, lineWidth: 1) }
                Text(family.title)
                    .font(.subheadline.weight(opinion == .fine ? .regular : .semibold))
                    .strikethrough(opinion == .avoided)
                if pieceCount > 0 {
                    Text("\(pieceCount)").font(.caption).opacity(0.8)
                }
                if let symbol {
                    Image(systemName: symbol).font(.caption.weight(.semibold))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(opinion == .loved ? Theme.onTerracotta : Theme.inkMuted)
            .background(opinion == .loved ? Theme.terracotta : Theme.card, in: .capsule)
            .overlay(Capsule().strokeBorder(opinion == .loved ? .clear : Theme.line))
            .animation(.easeOut(duration: 0.15), value: opinion)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(family.title), \(pieceCount) \(pieceCount == 1 ? "piece" : "pieces")")
        .accessibilityValue(opinion.spoken)
        .accessibilityHint("Adds it to the list chosen above, or takes it off")
    }

    private var symbol: String? {
        switch opinion {
        case .loved: "heart.fill"
        case .avoided: "nosign"
        case .fine: nil
        }
    }
}

#if DEBUG
#Preview {
    @Previewable @State var preferences = StylePreferences(lovedColors: [.navy], avoidedColors: [.yellow])
    ScrollView {
        StylePreferencesEditor(preferences: $preferences, pieceCounts: [.navy: 6, .yellow: 1]).padding()
    }
    .editorialCanvas()
}
#endif
