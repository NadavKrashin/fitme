#if STAGING
import Foundation
import os
import SwiftData

/// FitMe β's side of the closet file: checking a file into a candidate store, and switching to it at the next cold
/// launch in a way a kill at any moment can't break. Staging and Debug only: a Release binary has none of this, so
/// a pending import or record left in its sandbox does nothing.
///
/// On disk, in Application Support beside the default `FitMe.store`:
/// - `ClosetImports/<id>/`: one unpacked file each; the store is `store/FitMe.store` inside it.
/// - `ClosetImports/active.json`: which of them the app opens. Missing or unreadable: the default store (unreadable
///   also keeps every import, since which one was in use isn't known).
/// - `ClosetImports/pending.json`: an import the user confirmed, applied at the next cold launch.
/// - `ClosetImports/outcome.json`: an import that didn't work, or an imported closet that lost its files, for the
///   Settings row.
struct ClosetImport {
    enum ImportError: Error {
        case newerApp
        case couldNotOpen
    }

    /// Which import a record names.
    struct Record: Codable, Equatable {
        var folder: String
    }

    /// Why the closet in use isn't the one the user chose.
    enum OutcomeReason: String, Codable {
        /// A confirmed import didn't open; the closet before it was kept.
        case importFailed
        /// The imported closet in use had lost its files; the default store was opened instead.
        case importedClosetMissing
    }

    /// Why the closet in use isn't the one the user chose, for the Settings row.
    struct Outcome: Codable, Equatable {
        var failedAt: Date
        var reason: OutcomeReason

        init(failedAt: Date, reason: OutcomeReason) {
            self.failedAt = failedAt
            self.reason = reason
        }

        /// Outcomes written before there was more than one reason were all failed imports.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            failedAt = try c.decode(Date.self, forKey: .failedAt)
            reason = try c.decodeIfPresent(OutcomeReason.self, forKey: .reason) ?? .importFailed
        }
    }

    /// Application Support in the app; a temporary folder in tests.
    let root: URL

    static let live = ClosetImport(root: .applicationSupportDirectory)

    var importsFolder: URL {
        root.appending(path: "ClosetImports")
    }

    var defaultStore: URL {
        root.appending(path: ClosetFile.storeName)
    }

    func folder(_ name: String) -> URL {
        importsFolder.appending(path: name)
    }

    func store(in name: String) -> URL {
        folder(name).appending(path: ClosetFile.storeFolder).appending(path: ClosetFile.storeName)
    }

    var activeFile: URL {
        importsFolder.appending(path: "active.json")
    }

    var pendingFile: URL {
        importsFolder.appending(path: "pending.json")
    }

    private var outcomeFile: URL {
        importsFolder.appending(path: "outcome.json")
    }

    // MARK: Checking a file

    /// Unpacks and checks `file` into a new folder, opens it with this build's models, and takes out what would send
    /// something by itself: every inbox draft, which `CaptureModel.resumePending` would otherwise send to Claude (and
    /// Google, for studio photos) at launch under FitMe β's own permission. Returns the folder's name. On any failure
    /// the folder is removed and the closet in use is untouched.
    func prepare(_ file: URL, appVersion: String) throws -> String {
        let name = UUID().uuidString
        do {
            try FileManager.default.createDirectory(at: importsFolder, withIntermediateDirectories: true)
            let manifest = try ClosetImportReader.unpack(file, into: folder(name))
            try open(name, madeBy: manifest.appVersion, appVersion: appVersion)
            return name
        } catch {
            remove(folder(name))
            throw error
        }
    }

    private func open(_ name: String, madeBy fileVersion: String, appVersion: String) throws {
        let container: ModelContainer
        do {
            container = try Persistence.makeContainer(url: store(in: name))
        } catch {
            Logger.demoData.error("An imported closet didn't open: \(String(describing: error))")
            let isNewer = fileVersion.compare(appVersion, options: .numeric) == .orderedDescending
            throw isNewer ? ImportError.newerApp : ImportError.couldNotOpen
        }
        let context = ModelContext(container)
        for draft in try context.fetch(FetchDescriptor<CaptureDraft>()) {
            context.delete(draft)
        }
        try Self.settleStudioPhotos(in: context)
    }

    /// A piece whose studio photo was on its way when the closet was exported would be sent again at launch: it
    /// fails instead, to be tried by hand.
    private static func settleStudioPhotos(in context: ModelContext) throws {
        // Filtered in Swift: a #Predicate on the Codable `studioState` enum silently matches nothing in SwiftData.
        for record in try context.fetch(FetchDescriptor<ItemRecord>()) where record.studioState == .pending {
            record.failStudio(.interrupted)
        }
        try context.save()
    }

    // MARK: Records

    func pending() -> Record? {
        read(Record.self, from: pendingFile)
    }

    func confirm(_ name: String) throws {
        try write(Record(folder: name), to: pendingFile)
    }

    /// Drops a confirmed import, or one still waiting for its answer, and its files.
    func cancel(_ name: String) {
        if pending()?.folder == name {
            remove(pendingFile)
        }
        remove(folder(name))
    }

    func outcome() -> Outcome? {
        read(Outcome.self, from: outcomeFile)
    }

    func clearOutcome() {
        remove(outcomeFile)
    }

    // MARK: Launch

    /// The store the app opens at a cold launch. A confirmed import is opened where it is; only once that works is
    /// the record that selects it written, and only after that is the closet before it removed. Killed before the
    /// record is written, the import is still pending and is tried again at the next launch; killed after, the new
    /// closet opens and the old one is removed then. An import that won't open is dropped, the closet before it
    /// opens as it was, and `outcome()` says so.
    func openStore(now: Date = .now) throws -> ModelContainer {
        let selection = selection()
        if let pending = pending() {
            if selection == .imported(pending.folder) {
                // Killed after the active record was written and before the pending one was removed: the switch
                // already happened, and trying it again could fail and throw away the closet in use.
                remove(pendingFile)
                clearOutcome()
            } else if let container = switchTo(pending, from: selection, now: now) {
                return container
            }
        }
        switch selection {
        case .defaultStore:
            let container = try Persistence.makeContainer(url: defaultStore)
            removeUnused(keeping: nil)
            return container
        case let .imported(name):
            guard FileManager.default.fileExists(atPath: store(in: name).path) else {
                // Opening it anyway would make an empty store in its place and keep using that without a word.
                Logger.demoData.error("The imported closet \(name) has no store; opening the default one")
                note(.importedClosetMissing, at: now)
                remove(activeFile)
                let container = try Persistence.makeContainer(url: defaultStore)
                removeUnused(keeping: nil)
                return container
            }
            let container = try Persistence.makeContainer(url: store(in: name))
            removeUnused(keeping: name)
            return container
        case .unknown:
            // Which closet was in use can't be told, so nothing is removed: a later fix of the record finds it.
            return try Persistence.makeContainer(url: defaultStore)
        }
    }

    /// Which store `active.json` selects.
    private enum Selection: Equatable {
        /// No record: nothing was ever imported.
        case defaultStore
        case imported(String)
        /// A record that can't be read.
        case unknown
    }

    private func selection() -> Selection {
        guard FileManager.default.fileExists(atPath: activeFile.path) else { return .defaultStore }
        guard let record = read(Record.self, from: activeFile) else { return .unknown }
        return .imported(record.folder)
    }

    /// Opens the confirmed import and selects it, or notes that it didn't work and returns nil to keep the old closet.
    private func switchTo(_ pending: Record, from selection: Selection, now: Date) -> ModelContainer? {
        do {
            let store = store(in: pending.folder)
            // Without this, opening would make an empty store where the unpacked one should be.
            guard FileManager.default.fileExists(atPath: store.path) else { throw ImportError.couldNotOpen }
            let container = try Persistence.makeContainer(url: store)
            // Again here: an import the previous build prepared and confirmed was unpacked without this, and the
            // launch would send its pending pieces.
            try Self.settleStudioPhotos(in: ModelContext(container))
            try write(Record(folder: pending.folder), to: activeFile)
            remove(pendingFile)
            clearOutcome()
            removeUnused(keeping: pending.folder)
            return container
        } catch {
            Logger.demoData.error("Couldn't switch to an imported closet: \(String(describing: error))")
            note(.importFailed, at: now)
            remove(pendingFile)
            // An unreadable record might name this very folder; it stays until the record can be read.
            if selection != .unknown {
                remove(folder(pending.folder))
            }
            return nil
        }
    }

    private func note(_ reason: OutcomeReason, at date: Date) {
        do {
            try write(Outcome(failedAt: date, reason: reason), to: outcomeFile)
        } catch {
            Logger.demoData.error("Couldn't note why the closet changed: \(String(describing: error))")
        }
    }

    /// Every unpacked import but the one in use, and the default store once an import replaced it: closets that were
    /// replaced, files checked and then turned down, and whatever a kill left half-made.
    private func removeUnused(keeping active: String?) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: importsFolder.path)) ?? []
        for name in names where name != active {
            let url = folder(name)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                remove(url)
            }
        }
        guard active != nil else { return }
        let storeFiles = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        // The store, its sidecars ("-wal", "-shm") and its photos (".FitMe_SUPPORT").
        let base = defaultStore.deletingPathExtension().lastPathComponent
        for name in storeFiles where name.hasPrefix(ClosetFile.storeName) || name == ".\(base)_SUPPORT" {
            remove(root.appending(path: name))
        }
    }

    // MARK: Files

    private func read<Value: Decodable>(_: Value.Type, from file: URL) -> Value? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            Logger.demoData.error("Couldn't read \(file.lastPathComponent): \(String(describing: error))")
            return nil
        }
    }

    /// Atomic: a kill leaves the old record or the new one, never half of one.
    private func write(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: importsFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }

    private func remove(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Logger.demoData.error("Couldn't remove \(url.lastPathComponent): \(String(describing: error))")
        }
    }
}
#endif
