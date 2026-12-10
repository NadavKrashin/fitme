import SwiftData
import SwiftUI

@main
struct FitMeApp: App {
    private let dependencies: AppDependencies
    private let container: ModelContainer
    @State private var capture: CaptureModel
    @State private var consent: AIConsentModel
    @State private var temperatureUnit: TemperatureUnitModel
    @State private var onboarding: OnboardingModel
    @State private var navigation = AppNavigation()
    /// One for the app's whole run: the chat screen comes and goes, and an answer still on its way must land in the
    /// conversation it was asked from.
    @State private var chat: ChatModel

    init() {
        Theme.applyNavigationBarAppearance()
        let container: ModelContainer
        do {
            container = try AppEnvironment.makeContainer()
        } catch {
            // Without its store the app can't show or save anything; crash with the cause rather than limp on.
            fatalError("Couldn't open the closet store: \(error)")
        }
        self.container = container
        let dependencies = AppEnvironment.stagingScreenshots(AppDependencies.live(), container: container)
        self.dependencies = dependencies
        let consent = AIConsentModel(store: dependencies.aiConsent)
        _consent = State(initialValue: consent)
        _temperatureUnit = State(initialValue: TemperatureUnitModel(
            store: dependencies.temperatureUnits,
            locale: .current
        ))
        _chat = State(initialValue: dependencies.makeChatModel(context: container.mainContext, consent: consent))
        // People who used FitMe before onboarding existed skip it; a first run closed part way goes on.
        let hasClothes = ((try? container.mainContext.fetchCount(FetchDescriptor<ItemRecord>())) ?? 0) > 0
        _onboarding = State(initialValue: OnboardingModel(
            store: UserDefaultsOnboarding(),
            hasClothes: hasClothes,
            owedAIExplanation: consent.owedExplanation
        ))
        _capture = State(initialValue: CaptureModel(
            processor: dependencies.photoProcessor,
            tagger: dependencies.tagger,
            studio: dependencies.studio,
            studioConsent: dependencies.aiConsent,
            activity: dependencies.appActivity,
            transport: URLSession.shared,
            context: container.mainContext
        ))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.dependencies, dependencies)
                .environment(capture)
                .environment(consent)
                .environment(temperatureUnit)
                .environment(chat)
                .environment(onboarding)
                .environment(navigation)
                .task {
                    // The test host opens the Simulator's own store: what's waiting there isn't for the tests to send.
                    guard !AppEnvironment.isHostingTests else { return }
                    await capture.resumePending()
                }
        }
        .modelContainer(container)
    }
}
