import Foundation
import MarketplaceKit
import os

/// Whether Settings offers "Export closet". FitMe β always does; FitForMe only on a TestFlight install, so the owner
/// can move his closet to FitMe β and people who got it from the App Store never see it.
protocol ClosetExportVisibility: Sendable {
    func showsExport() async -> Bool
}

/// The same answer every time: Staging and Debug builds (true), and tests and previews.
struct FixedExportVisibility: ClosetExportVisibility {
    let shows: Bool

    func showsExport() async -> Bool {
        shows
    }
}

/// Where this install came from, as far as export cares.
enum InstallSource: Sendable {
    case testFlight
    case elsewhere
}

/// Asks where the app was installed from, once per launch, and shows export only for TestFlight. Hidden while the
/// answer is on its way and when the lookup fails: in the Simulator, for one, `AppDistributor.current` never answers.
actor DistributorExportVisibility: ClosetExportVisibility {
    private let lookUp: @Sendable () async throws -> InstallSource
    private var answer: Task<Bool, Never>?

    init(lookUp: @escaping @Sendable () async throws -> InstallSource) {
        self.lookUp = lookUp
    }

    func showsExport() async -> Bool {
        if let answer {
            return await answer.value
        }
        let lookUp = lookUp
        let task = Task {
            do {
                return try await lookUp() == .testFlight
            } catch {
                Logger.settings.error("Couldn't tell where FitMe was installed from: \(String(describing: error))")
                return false
            }
        }
        answer = task
        return await task.value
    }

    /// MarketplaceKit's answer (iOS 17.4 and later; earlier, never TestFlight as far as export goes).
    @Sendable
    static func installSource() async throws -> InstallSource {
        guard #available(iOS 17.4, *) else { return .elsewhere }
        switch try await AppDistributor.current {
        case .testFlight: return .testFlight
        default: return .elsewhere
        }
    }
}

extension AppEnvironment {
    /// FitMe β shows export without asking; FitForMe asks `lookUp` where it was installed from.
    func closetExportVisibility(
        lookUp: @escaping @Sendable () async throws -> InstallSource = DistributorExportVisibility.installSource
    ) -> any ClosetExportVisibility {
        switch self {
        case .staging: FixedExportVisibility(shows: true)
        case .production: DistributorExportVisibility(lookUp: lookUp)
        }
    }
}
