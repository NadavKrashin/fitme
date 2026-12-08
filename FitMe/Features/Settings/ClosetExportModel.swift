import Foundation
import Observation
import os
import SwiftData

/// "Export closet": a snapshot of the store packed into a closet file, then handed to the share sheet. The file and
/// everything made on the way are removed when the sheet closes, and what a killed export left behind is removed at
/// the next one.
@MainActor
@Observable
final class ClosetExportModel {
    enum State: Equatable {
        case idle
        /// How much of the file is written, 0...1.
        case working(Double)
        case ready(URL)
        case failed(String)
    }

    static let failureMessage = "Couldn't make the file. Your iPhone may be out of space."

    private(set) var state = State.idle
    private let container: ModelContainer
    /// Holds only exports; emptied at the start of each one.
    private let workFolder: URL
    private let now: () -> Date
    private var current: URL?

    init(
        container: ModelContainer,
        workFolder: URL = URL.temporaryDirectory.appending(path: "ClosetExport"),
        now: @escaping () -> Date = { .now }
    ) {
        self.container = container
        self.workFolder = workFolder
        self.now = now
    }

    var isWorking: Bool {
        if case .working = state {
            return true
        }
        return false
    }

    /// The finished file, while the share sheet shows it.
    var readyFile: URL? {
        if case let .ready(url) = state {
            return url
        }
        return nil
    }

    func export() async {
        guard !isWorking, current == nil else { return }
        state = .working(0)
        do {
            state = try await .ready(makeFile())
        } catch {
            Logger.settings.error("Couldn't export the closet: \(String(describing: error))")
            finishSharing()
            state = .failed(Self.failureMessage)
        }
    }

    /// The share sheet closed, shared or not.
    func finishSharing() {
        if let current {
            remove(current)
        }
        current = nil
        if case .ready = state {
            state = .idle
        }
    }

    private func makeFile() async throws -> URL {
        // Whatever is here was left by an export the app was killed in the middle of.
        remove(workFolder)
        let folder = workFolder.appending(path: UUID().uuidString)
        current = folder
        let snapshot = folder.appending(path: ClosetFile.storeFolder)
        try ClosetSnapshot.copy(container, into: snapshot)
        let date = now()
        let file = folder.appending(path: ClosetFile.fileName(on: date))
        let manifest = ClosetFileManifest.thisApp(createdAt: date)
        try await Task.detached(priority: .userInitiated) {
            try ClosetArchiveWriter.write(snapshot: snapshot, manifest: manifest, to: file) { fraction in
                Task { @MainActor in self.report(fraction) }
            }
        }.value
        remove(snapshot)
        return file
    }

    private func report(_ fraction: Double) {
        if case .working = state {
            state = .working(fraction)
        }
    }

    private func remove(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Logger.settings.error("Couldn't remove an export's files: \(String(describing: error))")
        }
    }
}
