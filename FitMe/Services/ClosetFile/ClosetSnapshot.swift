import CoreData
import Foundation
import SwiftData

/// A consistent copy of the open store, its photos included, in a folder of its own.
enum ClosetSnapshot {
    enum SnapshotError: Error {
        case noStoreFile
        case noModel
    }

    /// Saves what's waiting, then copies the store into `folder` with Core Data's own copy, which carries the WAL's
    /// committed changes and the photos kept outside the database file (shown by `ClosetFileTests`).
    ///
    /// On the main actor on purpose: every write to the closet goes through the main context, so while this runs
    /// nothing can save half-way through the copy (capture finishing a photo in the background saves on the main
    /// actor too). On APFS the copy clones the files, so it takes a few hundredths of a second even for hundreds of
    /// megabytes.
    @MainActor
    static func copy(_ container: ModelContainer, into folder: URL) throws {
        try container.mainContext.save()
        guard let source = container.configurations.first?.url else { throw SnapshotError.noStoreFile }
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: Persistence.models) else {
            throw SnapshotError.noModel
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try NSPersistentStoreCoordinator(managedObjectModel: model).replacePersistentStore(
            at: folder.appending(path: ClosetFile.storeName),
            destinationOptions: nil,
            withPersistentStoreFrom: source,
            sourceOptions: nil,
            type: .sqlite
        )
    }
}
