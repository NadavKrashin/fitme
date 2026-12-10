import FitEngine
import SwiftData
import SwiftUI

/// The first run: what FitMe does, the AI explanation, the weather, the person's taste, and the first clothes.
struct OnboardingView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [StyleProfileRecord]
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(AIConsentModel.self) private var consent
    @Environment(AppNavigation.self) private var navigation
    @State private var isLocating = false
    /// Room for a row's icon, growing with the text size so large icons don't overlap the text.
    @ScaledMetric(relativeTo: .title3) private var iconWidth: CGFloat = 28

    var body: some View {
        Group {
            switch onboarding.step {
            case .welcome: welcome
            case .ai:
                let kind = AIExplanation.onOnboarding(owed: consent.owedExplanation)
                AIExplanationView(kind: kind) {
                    consent.accept(kind)
                    onboarding.advance()
                } onDecline: {
                    consent.decline(kind)
                    onboarding.advance()
                }
            case .weather: weather
            case .style: style
            case .closet: closet
            }
        }
        .animation(.easeInOut(duration: 0.25), value: onboarding.step)
        .safeAreaInset(edge: .top) { progress }
        .background(Theme.canvas)
        .tint(Theme.terracotta)
    }

    /// Where the first run stands, and the way back: five screens with no end in sight read as a chore.
    private var progress: some View {
        let steps = OnboardingModel.Step.allCases
        return HStack(spacing: 12) {
            Button("Back", systemImage: "chevron.backward") { onboarding.back() }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .opacity(onboarding.step == steps.first ? 0 : 1)
                // Not while the location is being asked: the answer would land on another step.
                .disabled(onboarding.step == steps.first || isLocating)
            HStack(spacing: 6) {
                ForEach(steps, id: \.self) { step in
                    Capsule()
                        .fill(step.rawValue <= onboarding.step.rawValue ? Theme.terracotta : Theme.line)
                        .frame(height: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(onboarding.step.rawValue + 1) of \(steps.count)")
        }
        .padding(.leading, Theme.gutter - 14)
        .padding(.trailing, Theme.gutter)
        .background(Theme.canvas)
    }

    // MARK: Steps

    private var welcome: some View {
        page(
            mark: .logo,
            title: "Welcome to FitMe",
            message: "Your clothes, in one place, and the outfits they make."
        ) {
            point("camera", "Photograph your closet", "Item after item; each one is cut out and tagged.")
            point("sun.max", "Dress for the day", "Outfits for the weather, the occasion and your taste.")
            point("suitcase", "Pack less", "The fewest pieces that dress every day of a trip.")
        } actions: {
            Button("Get started") { onboarding.advance() }
                .buttonStyle(.pill(.primary))
        }
    }

    private var weather: some View {
        page(
            mark: .symbol("cloud.sun"),
            title: "Dressed for the weather",
            message: "FitMe uses your approximate location, rounded to about 1 km, to get today's weather. Without "
                + "it, you set the temperature yourself."
        ) {
            Button {
                isLocating = true
                Task {
                    // Asks for permission, then warms up today's forecast; a refusal is fine.
                    _ = try? await dependencies.weather.forecastHere()
                    isLocating = false
                    // Only from this step: the answer mustn't move someone who has since gone elsewhere.
                    if onboarding.step == .weather {
                        onboarding.advance()
                    }
                }
            } label: {
                if isLocating {
                    ProgressView().tint(Theme.onTerracotta)
                } else {
                    Text("Use my location")
                }
            }
            .buttonStyle(.pill(.primary))
            .disabled(isLocating)
            Button("Not now") { onboarding.advance() }
                .buttonStyle(.pill(.quiet))
                .disabled(isLocating)
        }
    }

    /// Each tap is saved as it's made (as on Your style), so leaving this step keeps what was chosen. Whose clothes
    /// FitMe styles must be chosen to go on; the taste below it can be left for later.
    private var style: some View {
        let canContinue = Self.canLeaveStyleStep(wardrobe)
        return page(
            mark: .symbol("paintpalette"),
            title: "What do you like to wear?",
            message: "FitMe puts the outfits you'd pick first. You can change this any time in Settings, under "
                + "Your style."
        ) {
            StylePreferencesEditor(preferences: FeedbackRecorder(context: modelContext).statedTaste)
        } actions: {
            if !canContinue {
                Text(Self.chooseClothesNote)
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }
            Button("Continue") { onboarding.advance() }
                .buttonStyle(.pill(.primary))
                .disabled(!canContinue)
                .accessibilityHint(canContinue ? "" : Self.chooseClothesNote)
        }
    }

    /// What the style step asks before it lets the person on.
    static let chooseClothesNote = "Choose Men's, Women's or Both to continue."

    /// The style step goes on once whose clothes FitMe styles is chosen; colors, styles and fit stay optional.
    static func canLeaveStyleStep(_ wardrobe: Wardrobe?) -> Bool {
        wardrobe != nil
    }

    /// Nil until it's chosen on the style step.
    private var wardrobe: Wardrobe? {
        profiles.first?.profile.preferences.wardrobe
    }

    private var closet: some View {
        let example = Self.closetExample(
            isAIOn: consent.isAllowed,
            studioMaySend: consent.studioMaySend,
            buildMakesStudio: dependencies.studio != nil
        )
        return page(
            mark: .symbol("camera"),
            title: "Add your first clothes",
            message: "Three photos are enough for a first outfit: a top, bottoms and shoes. "
                + (Wardrobe(chosen: wardrobe).dressAndShoes.map { $0 + " " } ?? "")
                + "Take them now or choose photos you already have."
        ) {
            AddClothesExample(showsStudio: example.showsStudio)
            Text(example.line)
                .foregroundStyle(Theme.inkMuted)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.photoTips, id: \.self) { tip in
                    Label {
                        Text(tip)
                    } icon: {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Theme.terracotta)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                }
            }
        } actions: {
            Button("Take photos") { start(.camera) }
                .buttonStyle(.pill(.primary))
            Button("Choose from library") { start(.library) }
                .buttonStyle(.pill(.quiet))
            Button("Later") { onboarding.finish() }
                .font(.subheadline.weight(.semibold))
                .padding(.top, 4)
        }
    }

    /// What the closet step's example shows: the studio photo FitMe would make, when it would make one.
    enum ClosetExample: Equatable {
        case studioPhoto
        case aiWithoutStudio
        case noAI

        var showsStudio: Bool {
            self == .studioPhoto
        }

        /// The line under the example: what happens to each photo.
        var line: String {
            switch self {
            case .studioPhoto: "FitMe turns each photo into a clean picture and fills in the details for you to check."
            case .aiWithoutStudio: "FitMe removes the background and fills in the details for you to check."
            case .noAI: "FitMe removes the background, and you fill in the details."
            }
        }
    }

    /// A studio photo needs permission to send and a build that can make one; without either, the details can still
    /// be filled in while AI is on.
    static func closetExample(isAIOn: Bool, studioMaySend: Bool, buildMakesStudio: Bool) -> ClosetExample {
        if studioMaySend, buildMakesStudio {
            return .studioPhoto
        }
        return isAIOn ? .aiWithoutStudio : .noAI
    }

    static let photoTips = ["One piece per photo", "The whole piece in the picture", "Any background works"]

    private func start(_ source: AddSource) {
        onboarding.finish()
        navigation.addClothes(source)
    }

    // MARK: Layout

    /// One thing FitMe does, on the welcome page.
    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.terracotta)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Theme.ink)
                Text(detail).font(.subheadline).foregroundStyle(Theme.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func page(
        mark: PageMark,
        title: String,
        message: String,
        @ViewBuilder actions: () -> some View
    ) -> some View {
        page(mark: mark, title: title, message: message, content: { EmptyView() }, actions: actions)
    }

    /// `content` goes under the message, for a page that shows or asks for more.
    private func page(
        mark: PageMark,
        title: String,
        message: String,
        @ViewBuilder content: () -> some View,
        @ViewBuilder actions: () -> some View
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mark.accessibilityHidden(true)
                Text(title)
                    .font(Theme.title(32))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(Theme.inkMuted)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 48)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                actions()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
            .background(Theme.canvas)
        }
    }
}

/// What sits above a page's title: the app's logo on the welcome page, a symbol on the others.
private enum PageMark: View {
    case logo
    case symbol(String)

    var body: some View {
        switch self {
        case .logo:
            Image(.logo)
                .resizable()
                .frame(width: Theme.logoSide, height: Theme.logoSide)
                .clipShape(RoundedRectangle(cornerRadius: Theme.logoRadius, style: .continuous))
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: 34))
                .foregroundStyle(Theme.terracotta)
        }
    }
}
