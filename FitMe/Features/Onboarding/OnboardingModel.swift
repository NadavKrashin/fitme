import Foundation
import Observation

protocol OnboardingStoring: Sendable {
    func isDone() -> Bool
    func markDone()
    /// The step a first run had reached; nil when it never started.
    func savedStep() -> Int?
    func save(step: Int)
}

/// Onboarding's "done" flag in UserDefaults (the standard suite unless a test passes its own).
struct UserDefaultsOnboarding: OnboardingStoring {
    static let key = "onboardingDone"
    static let stepKey = "onboardingStep"
    var suiteName: String?

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func isDone() -> Bool {
        defaults.bool(forKey: Self.key)
    }

    func markDone() {
        defaults.set(true, forKey: Self.key)
    }

    func savedStep() -> Int? {
        defaults.object(forKey: Self.stepKey) as? Int
    }

    func save(step: Int) {
        defaults.set(step, forKey: Self.stepKey)
    }
}

/// A first run in five steps: what FitMe does, the AI explanation, the weather (location asked only on a tap), the
/// colors and styles the person likes (Your style, which can be skipped), and the first clothes. Each permission is
/// asked when its reason is on screen, never all at once on launch.
@MainActor
@Observable
final class OnboardingModel {
    enum Step: Int, CaseIterable {
        case welcome, ai, weather, style, closet
    }

    private(set) var isDone: Bool
    private(set) var step: Step = .welcome
    private let store: any OnboardingStoring

    /// Where a launch finds the first run:
    /// - **Clothes in the closet:** someone who used FitMe before onboarding existed. They skip it.
    /// - **A step on record:** a first run that was closed part way. It goes on from that step, whatever was
    ///   answered on it: going Back to the AI step and reopening the app there both show it. A step past the AI one
    ///   while its explanation is still owed goes back to it: "Take photos" would otherwise finish the run and open
    ///   the camera as the explanation's sheet appears.
    /// - **Nothing on record, the AI explanation answered:** a first run left on a build that didn't record its
    ///   step, or an empty closet from before onboarding. Either way the rest of the run is what's missing.
    /// - **Nothing at all:** a new user.
    init(store: any OnboardingStoring, hasClothes: Bool, owedAIExplanation: AIExplanation?) {
        self.store = store
        if hasClothes, !store.isDone() {
            store.markDone()
        }
        isDone = store.isDone()
        let reached = store.savedStep().flatMap(Step.init(rawValue:))
        step = switch (reached, owedAIExplanation) {
        case let (reached?, owed): owed != nil && reached.rawValue > Step.ai.rawValue ? .ai : reached
        case (nil, .firstRun): .welcome
        case (nil, .update): .ai
        case (nil, nil): .weather
        }
        if !isDone, reached != step {
            store.save(step: step.rawValue)
        }
    }

    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else {
            finish()
            return
        }
        step = next
        store.save(step: next.rawValue)
    }

    /// A step back, for a choice someone wants to look at again. The first step has none.
    func back() {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
        store.save(step: previous.rawValue)
    }

    func finish() {
        store.markDone()
        isDone = true
    }
}
