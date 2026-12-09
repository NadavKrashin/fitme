import FitEngine
import SwiftUI

/// Whose clothes FitMe styles, then the taste someone states themselves: colors they love or avoid, the styles they
/// lean to, and how they like their clothes to fit. Each question has one control: a three-way choice, a palette, a
/// row that opens a list, and another three-way choice. It was a wall of thirty-one chips with counts on them, which
/// read as buttons to work through.
struct StylePreferencesEditor: View {
    @Binding var preferences: StylePreferences
    /// The colors the closet's clothes come in; empty before there's a closet. With one, the palette shows these
    /// first and the rest apart, since a choice about a color nobody owns changes nothing yet.
    var closetColors: Set<ColorFamily> = []
    /// The list a tap on a color adds to or takes from. Chosen in plain sight: a tap that meant "love" once and
    /// "avoid" twice had to be read about to be found.
    @State private var marking = ColorOpinion.loved
    @State private var isChoosingStyles = false
    /// Whether the colors nobody in this closet wears are open. They start closed: fewer things to look at.
    @State private var showsOtherColors = false
    /// Wide enough for "Dark brown" on two lines; grows with the text size, so larger text gets fewer columns.
    @ScaledMetric(relativeTo: .caption) private var swatchColumn: CGFloat = 56

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Read once: the binding fetches what is stored each time it is asked.
        let current = preferences
        return VStack(alignment: .leading, spacing: 24) {
            clothes
            colors(current)
            styles(current)
            fit
        }
        .sheet(isPresented: $isChoosingStyles) {
            StyleChoicesView(preferences: $preferences)
        }
    }

    // MARK: Clothes

    /// None of the three is chosen until the person picks one; until then FitMe styles as it always did, for men.
    private var clothes: some View {
        group("Clothes") {
            if textSize.isAccessibilitySize {
                clothesPicker.pickerStyle(.menu).tint(Theme.terracotta)
            } else {
                clothesPicker.pickerStyle(.segmented)
            }
            note("FitMe styles outfits and suggests staples for these.")
        }
    }

    private var clothesPicker: some View {
        Picker("Clothes FitMe styles", selection: $preferences.wardrobe) {
            // A menu shows its selection's text, so it needs one for no choice yet; three segments show none.
            if textSize.isAccessibilitySize, preferences.wardrobe == nil {
                Text("Choose").tag(Wardrobe?.none)
            }
            ForEach(Wardrobe.allCases, id: \.self) { wardrobe in
                Text(wardrobe.title).tag(Wardrobe?.some(wardrobe))
            }
        }
    }

    // MARK: Colors

    private func colors(_ current: StylePreferences) -> some View {
        let palette = Self.palette(closetColors: closetColors)
        return group("Colors") {
            Picker("Marking colors as", selection: $marking) {
                Text("Love").tag(ColorOpinion.loved)
                Text("Avoid").tag(ColorOpinion.avoided)
            }
            .pickerStyle(.segmented)
            note(Self.colorNote(marking))
            swatches(palette.mine, current)
            if !palette.others.isEmpty {
                otherColors(palette.others, current)
            }
        }
    }

    private func swatches(_ families: [ColorFamily], _ current: StylePreferences) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: swatchColumn), spacing: 8, alignment: .top)],
            spacing: 14
        ) {
            ForEach(families, id: \.self) { family in
                let opinion = current.opinion(of: family)
                ColorSwatch(family: family, opinion: opinion, hint: Self.tapHint(marking: marking, on: opinion)) {
                    preferences.set(Self.opinion(after: marking, on: opinion), for: family)
                }
            }
        }
        .padding(.top, 4)
    }

    /// The colors that aren't in the closet, behind one line. While one of them is marked they stay in sight under
    /// a plain heading: a line that offered to fold them away and couldn't would be a button that does nothing.
    @ViewBuilder
    private func otherColors(_ families: [ColorFamily], _ current: StylePreferences) -> some View {
        let title = "Colors not in your closet yet"
        if Self.hasOpinion(on: families, in: current) {
            note(title).padding(.top, 6)
            swatches(families, current)
        } else {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showsOtherColors.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(title)
                    Image(systemName: showsOtherColors ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.terracotta)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsOtherColors ? "Shown" : "Hidden")
            if showsOtherColors {
                swatches(families, current)
            }
        }
    }

    // MARK: Styles

    private func styles(_ current: StylePreferences) -> some View {
        group("Styles") {
            Button {
                isChoosingStyles = true
            } label: {
                HStack {
                    Text(Self.stylesLine(current.styles))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(current.styles.isEmpty ? Theme.terracotta : Theme.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.inkMuted)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Styles")
            .accessibilityValue(Self.stylesLine(current.styles))
            .accessibilityHint("Opens the list of styles")
        }
    }

    // MARK: Fit

    private var fit: some View {
        group("Fit") {
            // Three words in a row can't grow with the largest text sizes; a menu can.
            if textSize.isAccessibilitySize {
                fitPicker.pickerStyle(.menu).tint(Theme.terracotta)
            } else {
                fitPicker.pickerStyle(.segmented)
            }
            note("Outfits cut the way you like come first.")
        }
    }

    private var fitPicker: some View {
        Picker("The fit you like", selection: $preferences.fit) {
            Text(FitLeaning.fitted.title).tag(FitLeaning?.some(.fitted))
            Text("No preference").tag(FitLeaning?.none)
            Text(FitLeaning.relaxed.title).tag(FitLeaning?.some(.relaxed))
        }
    }

    // MARK: What the screen says

    /// The palette in two parts: the closet's own colors, then the rest. Before there's a closet, all of it at once.
    static func palette(closetColors: Set<ColorFamily>) -> (mine: [ColorFamily], others: [ColorFamily]) {
        guard !closetColors.isEmpty else { return (ColorFamily.allCases, []) }
        return (
            ColorFamily.allCases.filter(closetColors.contains),
            ColorFamily.allCases.filter { !closetColors.contains($0) }
        )
    }

    /// Whether any of the colors is loved or avoided.
    static func hasOpinion(on families: [ColorFamily], in preferences: StylePreferences) -> Bool {
        families.contains { preferences.opinion(of: $0) != .fine }
    }

    /// What a tap does to a color while one list is being filled: it joins that list, or leaves it if it was on it.
    /// A color on the other list moves over.
    static func opinion(after marking: ColorOpinion, on current: ColorOpinion) -> ColorOpinion {
        current == marking ? .fine : marking
    }

    static func colorNote(_ marking: ColorOpinion) -> String {
        "Tap a color you \(marking == .avoided ? "avoid" : "love"). Tap it again to clear it."
    }

    /// For VoiceOver: what a tap on a color would do now.
    static func tapHint(marking: ColorOpinion, on current: ColorOpinion) -> String {
        switch opinion(after: marking, on: current) {
        case .loved: "Marks it as a color you love"
        case .avoided: "Marks it as a color you avoid"
        case .fine: "Clears it"
        }
    }

    /// The styles row: what's chosen, in the order the styles are offered, or the invitation to choose.
    static func stylesLine(_ chosen: Set<StyleTag>) -> String {
        chosen.isEmpty
            ? "Choose up to \(StylePreferences.maxStyles)"
            : StylePreferences.styleChoices.filter(chosen.contains).map(\.title).joined(separator: ", ")
    }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.inkMuted)
    }
}

/// A color in the palette and what the user thinks of it. Loved: ringed, with a heart. Avoided: struck through,
/// swatch and name, with a "no" sign. Never by color alone, and the swatch keeps its color: faded, red read as pink.
private struct ColorSwatch: View {
    let family: ColorFamily
    let opinion: ColorOpinion
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Circle()
                    .fill(family.swatch)
                    .overlay { Circle().strokeBorder(Theme.line, lineWidth: 1) }
                    .overlay { strike.opacity(opinion == .avoided ? 1 : 0) }
                    .frame(width: 40, height: 40)
                    .padding(4)
                    .overlay {
                        Circle().strokeBorder(Theme.terracotta, lineWidth: 2).opacity(opinion == .loved ? 1 : 0)
                    }
                    .overlay(alignment: .bottomTrailing) { badge }
                Text(family.title)
                    .font(.caption.weight(opinion == .loved ? .semibold : .regular))
                    .strikethrough(opinion == .avoided)
                    .foregroundStyle(opinion == .loved ? Theme.ink : Theme.inkMuted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .contentShape(.rect)
            .animation(.easeOut(duration: 0.15), value: opinion)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(family.title)
        .accessibilityValue(opinion.spoken)
        .accessibilityHint(hint)
    }

    /// Light with a dark core, so it shows on a white swatch and on a black one.
    private var strike: some View {
        ZStack {
            Strike().stroke(Theme.card, lineWidth: 5)
            Strike().stroke(Theme.ink, lineWidth: 2)
        }
    }

    @ViewBuilder private var badge: some View {
        if let symbol {
            // A fixed size, like the swatch it sits on: the name beside it is what grows with the text size.
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(opinion == .loved ? Theme.onTerracotta : Theme.card)
                .frame(width: 20, height: 20)
                .background(opinion == .loved ? Theme.terracotta : Theme.ink, in: .circle)
        }
    }

    private var symbol: String? {
        switch opinion {
        case .loved: "heart.fill"
        case .avoided: "nosign"
        case .fine: nil
        }
    }
}

/// A line across a swatch, from its lower left to its upper right.
private struct Strike: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let inset = rect.width * 0.15
        path.move(to: CGPoint(x: rect.minX + inset, y: rect.maxY - inset))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY + inset))
        return path
    }
}

#if DEBUG
#Preview {
    @Previewable @State var preferences = StylePreferences(lovedColors: [.navy], avoidedColors: [.yellow])
    ScrollView {
        StylePreferencesEditor(preferences: $preferences, closetColors: [.navy, .white, .denim, .khaki]).padding()
    }
    .editorialCanvas()
}
#endif
