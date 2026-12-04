import FitEngine
import SwiftData
import SwiftUI

/// Services the app needs, created once at launch and handed to features through the SwiftUI environment.
/// Previews and tests build their own with fakes.
struct AppDependencies: Sendable {
    let secrets: any SecretStore
    /// How this build reaches Claude: Settings asks for an API key only for `.ownKey`.
    let claudeAccess: ClaudeAccessKind
    /// Whether the user allowed sending data to Claude; every Claude request checks it.
    var aiConsent: any AIConsentStoring
    let outfitGenerator: OutfitGenerator
    let photoProcessor: any PhotoProcessing
    let tagger: any TaggingService
    /// The same tagger as capture's in the app; its own slot so the screenshot stage can give "Before you buy" a
    /// canned one while capture keeps the live one.
    var storeCheckTagger: any TaggingService
    var weather: any WeatherProviding
    let stylist: any OutfitStylist
    var stylistChat: any StylistChat
    let places: any PlaceSearching
    let tripWeather: any TripWeatherProviding
    let capsuleReviewer: any CapsuleReviewing
    let tripPlanner: TripPlanner
    let closetAnalyzer: ClosetAnalyzer
    var calendar: any CalendarReading
    let camera: any PhotoCapturing
    let thumbnails: ThumbnailCache

    static func live() -> AppDependencies {
        let secrets = KeychainSecretStore(service: Bundle.main.bundleIdentifier ?? "FitMe")
        let accessKind = ClaudeAccessKind.choose(proxyURL: AppEnvironment.proxyURL, environment: .current)
        let access: any ClaudeAccess = switch (accessKind, AppEnvironment.proxyURL) {
        case let (.proxy, url?):
            ProxyAccess(base: url, attest: DeviceAppAttest(), secrets: secrets, transport: URLSession.shared)
        case (.ownKey, _):
            OwnKeyAccess(apiKey: { try secrets.read(.claudeAPIKey) })
        default:
            UnavailableAccess()
        }
        let consent = UserDefaultsAIConsent()
        let claude = ClaudeClient(
            access: ConsentGatedAccess(inner: access, consent: consent),
            transport: URLSession.shared
        )
        let openMeteo = OpenMeteoTripWeather(transport: URLSession.shared)
        let tagger = ClaudeTaggingService(client: claude)
        return AppDependencies(
            secrets: secrets,
            claudeAccess: accessKind,
            aiConsent: consent,
            outfitGenerator: OutfitGenerator(),
            photoProcessor: ImagePipeline(),
            tagger: tagger,
            storeCheckTagger: tagger,
            weather: OpenMeteoWeatherService(locator: CoreLocationLocator(), transport: URLSession.shared),
            stylist: ClaudeStylist(client: claude),
            stylistChat: ClaudeStylistChat(client: claude),
            places: openMeteo,
            tripWeather: openMeteo,
            capsuleReviewer: ClaudeCapsuleReviewer(client: claude),
            tripPlanner: TripPlanner(),
            closetAnalyzer: ClosetAnalyzer(),
            calendar: EventKitCalendar(),
            camera: CameraService(),
            thumbnails: ThumbnailCache()
        )
    }

    @MainActor
    func makeTodayModel(anchor: Item?) -> TodayModel {
        TodayModel(
            generator: outfitGenerator,
            weatherService: weather,
            stylist: stylist,
            calendar: calendar,
            anchor: anchor
        )
    }

    @MainActor
    func makeChatModel(context: ModelContext, consent: AIConsentModel) -> ChatModel {
        ChatModel(context: context, stylist: stylistChat, consent: consent)
    }

    @MainActor
    func makeTripWizard(editing trip: TripRecord?) -> TripWizardModel {
        TripWizardModel(existing: trip, weatherService: tripWeather, planner: tripPlanner, calendar: calendar)
    }

    @MainActor
    func makeTripModel(_ trip: TripRecord, context: ModelContext) -> TripModel {
        TripModel(record: trip, planner: tripPlanner, reviewer: capsuleReviewer, context: context)
    }

    @MainActor
    func makeInsightsModel() -> InsightsModel {
        InsightsModel(analyzer: closetAnalyzer)
    }

    @MainActor
    func makeStoreCheckModel(context: ModelContext) -> StoreCheckModel {
        StoreCheckModel(processor: photoProcessor, tagger: storeCheckTagger, analyzer: closetAnalyzer, context: context)
    }

    #if DEBUG
    static func preview() -> AppDependencies {
        AppDependencies(
            secrets: InMemorySecretStore(),
            claudeAccess: .ownKey,
            aiConsent: PreviewConsent(),
            outfitGenerator: OutfitGenerator(),
            photoProcessor: ImagePipeline(),
            tagger: PreviewTaggingService(),
            storeCheckTagger: PreviewTaggingService(),
            weather: PreviewWeatherService(),
            stylist: PreviewStylist(),
            stylistChat: PreviewStylistChat(),
            places: PreviewTripWeather(),
            tripWeather: PreviewTripWeather(),
            capsuleReviewer: PreviewCapsuleReviewer(),
            tripPlanner: TripPlanner(),
            closetAnalyzer: ClosetAnalyzer(),
            calendar: PreviewCalendar(),
            camera: PreviewCamera(),
            thumbnails: ThumbnailCache()
        )
    }
    #endif
}

extension EnvironmentValues {
    @Entry var dependencies = AppDependencies.live()
}
