import FitEngine
import SwiftData
import SwiftUI

/// The one way to Your style, with a line on what's there now: "2 colors you love, 1 you avoid · minimal · 3 learned
/// pairings". It was also linked from Closet → Insights, and two doors to one room read as two different rooms.
struct YourStyleSection: View {
    @Query private var profiles: [StyleProfileRecord]
    @Query private var records: [ItemRecord]

    var body: some View {
        let profile = profiles.first?.profile ?? StyleProfile()
        // The closet is only read when something is hidden, and then only its ids.
        let hiddenCount = profile.rejectedOutfitIDs.isEmpty
            ? 0 : StyleSummary.hiddenCount(profile, closetIDs: Set(records.map(\.itemID)))
        Section {
            NavigationLink("Your style") { StyleView() }
        } footer: {
            Text(StyleSummary.line(for: profile, hiddenCount: hiddenCount))
        }
    }
}
