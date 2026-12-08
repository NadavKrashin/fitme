import SwiftUI

struct RootView: View {
    @Environment(AIConsentModel.self) private var consent
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(AppNavigation.self) private var navigation
    @Environment(TemperatureUnitModel.self) private var temperatureUnit
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: $navigation.tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)
            TripsView()
                .tabItem { Label("Trips", systemImage: "suitcase") }
                .tag(AppTab.trips)
            SavedView()
                .tabItem { Label("Saved", systemImage: "heart") }
                .tag(AppTab.saved)
            ClosetView()
                .tabItem { Label("Closet", systemImage: "hanger") }
                .tag(AppTab.closet)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(Theme.terracotta)
        .toolbarBackground(Theme.card, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .fullScreenCover(isPresented: .constant(!onboarding.isDone)) {
            OnboardingView()
        }
        // Onboarding asks this; the sheet only covers a choice that went missing since.
        .sheet(isPresented: .constant(onboarding.isDone && consent.consent == .notAsked)) {
            AIConsentView { consent.answer(allowed: $0) }
        }
        // The phone's temperature unit may have changed in its settings while FitMe was in the background.
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                temperatureUnit.followPhone(.autoupdatingCurrent)
            }
        }
    }
}

#if DEBUG
#Preview {
    RootView()
        .environment(\.dependencies, .preview())
        .environment(PreviewData.captureModel)
        .environment(AIConsentModel(store: PreviewConsent()))
        .environment(PreviewData.temperatureUnit)
        .environment(PreviewData.onboardingDone)
        .environment(PreviewData.chatModel)
        .environment(AppNavigation())
        .modelContainer(PreviewData.container)
}
#endif
