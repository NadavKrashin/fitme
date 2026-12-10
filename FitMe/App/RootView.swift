import SwiftUI

struct RootView: View {
    @Environment(AIConsentModel.self) private var consent
    @Environment(CaptureModel.self) private var capture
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
        // Onboarding shows the first explanation; this covers an answer that went missing since, and someone who
        // updated from 1.0, which asked about the chat and studio photos only when they were first used.
        .sheet(item: .constant(onboarding.isDone ? consent.owedExplanation : nil)) { kind in
            AIExplanationView(kind: kind) {
                consent.answer(sendingWaitingPhotosWith: capture) { $0.accept(kind) }
            } onDecline: {
                consent.decline(kind)
            }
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
