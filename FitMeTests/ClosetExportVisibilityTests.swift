import Testing
@testable import FitMe

@MainActor
struct ClosetExportVisibilityTests {
    private struct LookupFailed: Error {}

    @Test func stagingAlwaysShowsIt() async {
        let model = SettingsModel(secrets: InMemorySecretStore(), exportVisibility: FixedExportVisibility(shows: true))
        await model.loadExportVisibility()
        #expect(model.showsExport)
    }

    @Test(arguments: [(InstallSource.testFlight, true), (InstallSource.elsewhere, false)])
    func releaseShowsItOnlyOnTestFlight(_ source: InstallSource, shows: Bool) async {
        let visibility = DistributorExportVisibility { source }
        let model = SettingsModel(secrets: InMemorySecretStore(), exportVisibility: visibility)
        await model.loadExportVisibility()
        #expect(model.showsExport == shows)
    }

    @Test func aFailedLookupHidesIt() async {
        let visibility = DistributorExportVisibility { throw LookupFailed() }
        let model = SettingsModel(secrets: InMemorySecretStore(), exportVisibility: visibility)
        await model.loadExportVisibility()
        #expect(!model.showsExport)
    }

    @Test func itsHiddenWhileTheLookupIsOnItsWay() async {
        let gate = Gate()
        let visibility = DistributorExportVisibility {
            await gate.pass()
            return .testFlight
        }
        let model = SettingsModel(secrets: InMemorySecretStore(), exportVisibility: visibility)
        let loading = Task { await model.loadExportVisibility() }
        await gate.waitForArrivals(1)

        #expect(!model.showsExport)

        gate.open()
        await loading.value
        #expect(model.showsExport)
    }

    @Test func stagingShowsItWithoutAsking() async {
        let lookups = Counter()
        let visibility = AppEnvironment.staging.closetExportVisibility {
            lookups.add()
            return .elsewhere
        }
        #expect(await visibility.showsExport())
        #expect(lookups.total == 0)
    }

    @Test(arguments: [(InstallSource.testFlight, true), (InstallSource.elsewhere, false)])
    func productionAsksWhereItWasInstalledFrom(_ source: InstallSource, shows: Bool) async {
        let visibility = AppEnvironment.production.closetExportVisibility { source }
        #expect(await visibility.showsExport() == shows)
    }

    @Test func itAsksOncePerLaunch() async {
        let lookups = Counter()
        let visibility = DistributorExportVisibility {
            lookups.add()
            return .testFlight
        }

        _ = await visibility.showsExport()
        _ = await visibility.showsExport()

        #expect(lookups.total == 1)
    }
}
