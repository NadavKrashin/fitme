#if STAGING
import Foundation
import Observation
import os

/// "Import a closet file" in FitMe β's demo section: checks the file, asks before replacing anything, and leaves the
/// switch to the next cold launch (see `ClosetImport`).
@MainActor
@Observable
final class ClosetImportModel {
    enum State: Equatable {
        case idle
        case checking
        /// Checked and unpacked as `folder`; waiting for the user to say yes.
        case confirming(folder: String)
        /// Confirmed; applied when the app next opens.
        case pending(folder: String)
        case failed(String)
    }

    private(set) var state: State
    /// Said under the row when the closet opened isn't the one chosen: an import that didn't open, or an imported
    /// closet that lost its files.
    private(set) var lastImportNote: String?
    private let imports: ClosetImport
    private let appVersion: String

    init(imports: ClosetImport = .live, appVersion: String = ClosetImportModel.bundleVersion) {
        self.imports = imports
        self.appVersion = appVersion
        state = imports.pending().map { .pending(folder: $0.folder) } ?? .idle
        lastImportNote = imports.outcome().map(Self.note)
    }

    static var bundleVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    var isConfirming: Bool {
        if case .confirming = state {
            return true
        }
        return false
    }

    /// `file` is the one the user picked in Files: it's read under its security scope into a private copy first.
    func check(_ file: URL) async {
        switch state {
        case .checking, .confirming, .pending: return
        case .idle, .failed: break
        }
        state = .checking
        imports.clearOutcome()
        lastImportNote = nil
        let imports = imports
        let appVersion = appVersion
        do {
            let folder = try await Task.detached(priority: .userInitiated) {
                let copy = try Self.privateCopy(of: file)
                defer { Self.removeCopy(copy) }
                return try imports.prepare(copy, appVersion: appVersion)
            }.value
            state = .confirming(folder: folder)
        } catch {
            Logger.demoData.error("Couldn't import a closet file: \(String(describing: error))")
            state = .failed(Self.message(for: error))
        }
    }

    func confirm() {
        guard case let .confirming(folder) = state else { return }
        do {
            try imports.confirm(folder)
            state = .pending(folder: folder)
        } catch {
            Logger.demoData.error("Couldn't confirm a closet import: \(String(describing: error))")
            imports.cancel(folder)
            state = .failed("Couldn't save the import. Your iPhone may be out of space.")
        }
    }

    /// No to the question, or "Cancel import" before the next launch.
    func cancel() {
        switch state {
        case let .confirming(folder), let .pending(folder):
            imports.cancel(folder)
            state = .idle
        case .idle, .checking, .failed:
            break
        }
    }

    static func note(for outcome: ClosetImport.Outcome) -> String {
        switch outcome.reason {
        case .importFailed: "The import didn't work. Your old closet was kept."
        case .importedClosetMissing: "The imported closet's files were missing, so FitMe β opened an empty closet."
        }
    }

    nonisolated static func message(for error: Error) -> String {
        if case ClosetImport.ImportError.newerApp = error {
            return "This file was made by a newer FitMe. Update FitMe β first."
        }
        if error is ClosetImportReader.ReadError || error is ClosetImport.ImportError {
            return "This isn't a closet file FitMe β can open, or it's damaged. Nothing was changed."
        }
        return "Couldn't read the file. Your iPhone may be out of space. Nothing was changed."
    }

    private nonisolated static func removeCopy(_ copy: URL) {
        do {
            try FileManager.default.removeItem(at: copy)
        } catch {
            Logger.demoData.error("Couldn't remove a closet file's copy: \(String(describing: error))")
        }
    }

    /// Copied a piece at a time by the file system; the picked file may be in iCloud or another app's storage.
    private nonisolated static func privateCopy(of file: URL) throws -> URL {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                file.stopAccessingSecurityScopedResource()
            }
        }
        let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(ClosetFile.fileExtension)")
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }
}
#endif
