import Foundation
import UniformTypeIdentifiers

/// A closet as one file (".fitmecloset"): a copy of the whole store, photos included, packed with Apple Archive, to
/// move a closet from FitForMe into FitMe β. Inside, `manifest.json` comes first, then the store's folder.
enum ClosetFile {
    /// Declared as an exported type in FitMe/Info.plist.
    static let type = UTType(exportedAs: "io.github.nadavkrashin.fitme.closet")
    static let fileExtension = "fitmecloset"
    /// The layout and the manifest's shape. A build refuses a file with a version it doesn't know.
    static let formatVersion = 1
    static let manifestName = "manifest.json"
    static let storeFolder = "store"
    /// The store's own file in `storeFolder`; its photos sit beside it in Core Data's hidden support folder.
    static let storeName = "FitMe.store"

    /// "FitMe closet 2026-12-08.fitmecloset". The date is the phone's day, in digits whatever its language.
    static func fileName(on date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(
            format: "%04d-%02d-%02d",
            locale: Locale(identifier: "en_US_POSIX"),
            parts.year ?? 0,
            parts.month ?? 0,
            parts.day ?? 0
        )
        return "FitMe closet \(day).\(fileExtension)"
    }
}

/// What a closet file says about itself, and every file of the store it carries, so an import can tell a complete
/// file from a damaged one before anything is replaced.
struct ClosetFileManifest: Codable, Equatable {
    struct Entry: Codable, Equatable {
        /// Relative to the store's folder, e.g. "FitMe.store" or ".FitMe_SUPPORT/_EXTERNAL_DATA/<id>".
        var path: String
        var size: Int64
    }

    var formatVersion: Int
    var appVersion: String
    var build: String
    var bundleID: String
    var createdAt: Date
    var files: [Entry]
}

extension ClosetFileManifest {
    /// This app's details; the file list is filled in as the file is written.
    static func thisApp(createdAt: Date, bundle: Bundle = .main) -> ClosetFileManifest {
        let info = bundle.infoDictionary
        return ClosetFileManifest(
            formatVersion: ClosetFile.formatVersion,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "0",
            build: info?["CFBundleVersion"] as? String ?? "0",
            bundleID: bundle.bundleIdentifier ?? "",
            createdAt: createdAt,
            files: []
        )
    }
}
