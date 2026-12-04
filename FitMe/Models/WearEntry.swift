import FitEngine
import Foundation
import SwiftData

/// An outfit logged with "Wear this", so the day's outfit can be shown, taken back, and looked back on.
@Model
final class WearEntry {
    /// What a trip's plan keeps to find the wear it logged. Nil for wears logged before this was kept.
    var wearID: UUID?
    /// The engine's outfit id, to tell whether a suggestion is already today's outfit.
    var outfitID: String
    var itemIDs: [String]
    /// Raw `Occasion` value; stored as a string so it can be filtered on (SwiftData can't predicate on enums).
    var occasionRaw: String?
    var wornOn: Date
    /// When the wear was logged, which can be after `wornOn` (a trip day). Nil for wears logged before this was kept.
    var loggedAt: Date?
    /// Each piece's `lastWorn` before this wear, as JSON, so taking it back restores the date.
    private var previousLastWornData: Data
    /// A photo of the person in the outfit that day (JPEG), if they kept one. Stored outside the database file, and
    /// never sent anywhere: it is for them to look back on.
    @Attribute(.externalStorage) var photo: Data?
    /// When the photo was kept or last replaced; nil without one. Says a wear has a photo without reading the
    /// photo, and tells one photo from the one it replaced.
    var photoAddedAt: Date?
    /// Counts what was asked of the photo, on whichever screen: a slow import (a library photo still in iCloud)
    /// that finishes after a newer choice, or after the photo was removed, is dropped. Not stored.
    @Transient var photoChanges = 0

    init(
        outfit: Outfit,
        occasion: Occasion?,
        wornOn: Date,
        previousLastWorn: [String: Date],
        loggedAt: Date = .now
    ) {
        wearID = UUID()
        outfitID = outfit.id
        itemIDs = outfit.allItems.map(\.id)
        occasionRaw = occasion?.rawValue
        self.wornOn = wornOn
        self.loggedAt = loggedAt
        previousLastWornData = (try? JSONEncoder().encode(previousLastWorn)) ?? Data()
    }

    var occasion: Occasion? {
        occasionRaw.flatMap(Occasion.init(rawValue:))
    }

    /// The latest wear of an outfit that has a photo: what the outfit shows beside its flat-lay when it comes up
    /// again. `wears` holds any wears, in any order.
    static func latestWithPhoto(of outfitID: String, in wears: [WearEntry]) -> WearEntry? {
        wears.filter { $0.outfitID == outfitID && $0.hasPhoto }.max { $0.wornOn < $1.wornOn }
    }

    var hasPhoto: Bool {
        photoAddedAt != nil
    }

    /// "You, today", "You, yesterday", "You, Dec 4": whose photo it is and when it was taken, on the photo.
    func photoCaption(now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(wornOn, inSameDayAs: now) {
            return "You, today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(wornOn, inSameDayAs: yesterday) {
            return "You, yesterday"
        }
        let sameYear = calendar.isDate(wornOn, equalTo: now, toGranularity: .year)
        // The app's text is English, so the date is too, whatever the phone's language.
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US"))
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return "You, " + wornOn.formatted(sameYear ? style : style.year())
    }

    /// Item id → when it was last worn before this entry; absent if it had never been worn.
    var previousLastWorn: [String: Date] {
        (try? JSONDecoder().decode([String: Date].self, from: previousLastWornData)) ?? [:]
    }
}
