import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// Switching to an imported closet at a cold launch, and what a kill at each moment leaves.
@MainActor
struct ClosetImportLaunchTests {
    private func names(_ container: ModelContainer) throws -> [String] {
        try container.mainContext.fetch(FetchDescriptor<ItemRecord>()).map(\.name).sorted()
    }

    /// A closet file from the fixture, checked and confirmed in `place`.
    private func confirmedImport(in place: ImportPlace) async throws -> (fixture: ClosetFileFixture, folder: String) {
        let fixture = try ClosetFileFixture()
        let (_, file) = try await fixture.export()
        let folder = try place.imports.prepare(file, appVersion: "0.9.4")
        try place.imports.confirm(folder)
        return (fixture, folder)
    }

    @Test func aConfirmedImportReplacesTheClosetAtLaunch() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Renamed tee"])
        #expect(container.configurations.first?.url == place.imports.store(in: folder))
        #expect(place.imports.pending() == nil)
        #expect(!FileManager.default.fileExists(atPath: place.imports.defaultStore.path))
    }

    @Test func untilTheAppIsOpenedAgainTheClosetIsAsItWas() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, _) = try await confirmedImport(in: place)
        defer { fixture.remove() }

        let model = ClosetImportModel(imports: place.imports)
        #expect({
            if case .pending = model.state {
                true
            } else {
                false
            }
        }())
        #expect(try names(Persistence.makeContainer(url: place.imports.defaultStore)) == ["Kept"])
    }

    @Test func killedBeforeTheRecordIsWrittenTheOldClosetStaysAndTheImportIsTriedAgain() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        // The launch got as far as opening the imported store, and was killed there.
        _ = try Persistence.makeContainer(url: place.imports.store(in: folder))
        #expect(!FileManager.default.fileExists(atPath: place.imports.activeFile.path))
        #expect(try names(Persistence.makeContainer(url: place.imports.defaultStore)) == ["Kept"])
        #expect(place.imports.pending()?.folder == folder)

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Renamed tee"])
    }

    @Test func killedAfterTheRecordIsWrittenTheNewClosetOpensAndTheOldOneGoes() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        // The launch wrote the record selecting the import, and was killed before anything else.
        try JSONEncoder().encode(ClosetImport.Record(folder: folder)).write(to: place.imports.activeFile)
        let leftover = place.imports.folder("left-by-an-earlier-import")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Renamed tee"])
        #expect(!FileManager.default.fileExists(atPath: place.imports.defaultStore.path))
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        // Opening again keeps the imported closet.
        #expect(try names(place.imports.openStore()) == ["Renamed tee"])
    }

    @Test func anImportThatWontOpenKeepsTheOldClosetAndSaysSo() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        // Damaged on disk between the check and the launch.
        try Data("not a database".utf8).write(to: place.imports.store(in: folder))

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Kept"])
        #expect(place.imports.pending() == nil)
        #expect(!FileManager.default.fileExists(atPath: place.imports.folder(folder).path))
        #expect(place.imports.outcome()?.reason == .importFailed)
        #expect(ClosetImportModel(imports: place.imports).lastImportNote
            == "The import didn't work. Your old closet was kept.")
    }

    @Test func anOutcomeWrittenBeforeItHadAReasonWasAFailedImport() throws {
        let outcome = try JSONDecoder().decode(ClosetImport.Outcome.self, from: Data(#"{"failedAt":0}"#.utf8))

        #expect(outcome == ClosetImport.Outcome(
            failedAt: Date(timeIntervalSinceReferenceDate: 0),
            reason: .importFailed
        ))
    }

    @Test func aPendingImportCanBeCalledOff() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        let model = ClosetImportModel(imports: place.imports)

        model.cancel()

        #expect(model.state == .idle)
        #expect(!FileManager.default.fileExists(atPath: place.imports.folder(folder).path))
        #expect(try names(place.imports.openStore()) == ["Kept"])
    }

    @Test func anUnreadableRecordOpensTheDefaultStoreAndKeepsEveryImport() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        _ = try place.imports.openStore()
        try Data("{".utf8).write(to: place.imports.activeFile)

        let container = try place.imports.openStore()

        #expect(container.configurations.first?.url == place.imports.defaultStore)
        // Which import was in use isn't known, so none of them is removed.
        #expect(FileManager.default.fileExists(atPath: place.imports.store(in: folder).path))
    }

    @Test func aPendingImportWhoseFilesAreGoneKeepsTheOldCloset() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: place.imports.folder(folder))

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Kept"])
        #expect(!FileManager.default.fileExists(atPath: place.imports.activeFile.path))
        #expect(place.imports.pending() == nil)
        #expect(place.imports.outcome()?.reason == .importFailed)
    }

    @Test func anImportedClosetWhoseFilesAreGoneOpensTheDefaultStoreAndSaysSo() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        _ = try place.imports.openStore()
        try FileManager.default.removeItem(at: place.imports.folder(folder))

        let container = try place.imports.openStore()

        #expect(container.configurations.first?.url == place.imports.defaultStore)
        // No empty closet is made where the imported one was.
        #expect(!FileManager.default.fileExists(atPath: place.imports.folder(folder).path))
        #expect(!FileManager.default.fileExists(atPath: place.imports.activeFile.path))
        #expect(place.imports.outcome()?.reason == .importedClosetMissing)
        #expect(ClosetImportModel(imports: place.imports).lastImportNote
            == "The imported closet's files were missing, so FitMe β opened an empty closet.")
    }

    @Test func killedBetweenTheTwoRecordsTheImportedClosetIsKept() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        // The record selecting the import was written; the pending one wasn't removed yet. The record can't be
        // written again now, so a launch that tried would fail and must not take the closet in use with it.
        try JSONEncoder().encode(ClosetImport.Record(folder: folder)).write(to: place.imports.activeFile)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: place.imports.activeFile.path)
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: place.imports.activeFile.path)
        }

        let container = try place.imports.openStore()

        #expect(try names(container) == ["Renamed tee"])
        #expect(FileManager.default.fileExists(atPath: place.imports.store(in: folder).path))
        #expect(place.imports.pending() == nil)
        #expect(place.imports.outcome() == nil)
    }

    @Test func anImportedClosetSendsNothingByItself() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let fixture = try ClosetFileFixture()
        defer { fixture.remove() }
        // A draft mid-tagging and a piece whose studio photo was on its way when FitForMe exported.
        let item = try #require(fixture.container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first)
        // With something to draw from: a launch would send it again if the import left it pending.
        item.startStudio(phoneCutout: Data("cutout".utf8), source: Data("source".utf8))
        item.studioState = .pending
        try fixture.container.mainContext.save()
        let (_, file) = try await fixture.export()
        try place.imports.confirm(place.imports.prepare(file, appVersion: "0.9.4"))
        let container = try place.imports.openStore()
        let tagger = HeldTagger()
        tagger.release()
        let studio = FakeStudio()
        let transport = RecordingTransport(body: "")
        let consent = ConsentBox(.allowed, chat: .allowed, studio: .allowed)
        let capture = CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: tagger,
            studio: studio,
            studioConsent: consent,
            activity: FakeAppActivity(),
            transport: transport,
            context: container.mainContext
        )
        let stylist = HeldStylistChat()
        _ = ChatModel(context: container.mainContext, stylist: stylist, consent: AIConsentModel(store: consent))

        // What the app does at every launch.
        await capture.resumePending()

        #expect(tagger.calls == 0)
        #expect(studio.requests.isEmpty)
        #expect(stylist.calls.isEmpty)
        #expect(await transport.requests.isEmpty)
    }

    /// Confirmed by the build before, which left a piece's studio photo pending in the unpacked store: this launch
    /// switches to it and must not send it.
    @Test func aClosetSwitchedToAtLaunchSendsNothingByItself() async throws {
        let place = try ImportPlace()
        defer { place.remove() }
        let (fixture, folder) = try await confirmedImport(in: place)
        defer { fixture.remove() }
        // Written straight into the unpacked store, as an import prepared before pending pieces were settled left it.
        try {
            let unpacked = try Persistence.makeContainer(url: place.imports.store(in: folder))
            let item = try #require(unpacked.mainContext.fetch(FetchDescriptor<ItemRecord>()).first)
            item.startStudio(phoneCutout: Data("cutout".utf8), source: Data("source".utf8))
            item.studioState = .pending
            try unpacked.mainContext.save()
        }()
        let container = try place.imports.openStore()
        let studio = FakeStudio()
        let capture = CaptureModel(
            processor: FakePhotoProcessor(hasStudioSource: true),
            tagger: FakeTagger(),
            studio: studio,
            studioConsent: ConsentBox(.allowed, studio: .allowed),
            activity: FakeAppActivity(),
            transport: RecordingTransport(body: ""),
            context: container.mainContext
        )

        await capture.resumePending()

        #expect(studio.requests.isEmpty)
        let item = try #require(container.mainContext.fetch(FetchDescriptor<ItemRecord>()).first)
        #expect(item.studioState == .failed)
        #expect(item.studioFailureKind == .interrupted)
    }
}
