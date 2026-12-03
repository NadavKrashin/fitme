import FitEngine
import SwiftData
import SwiftUI

/// The closet as a whole: what to buy next, what's hard to style, the workhorses, what's resting, and a way to Your
/// style.
/// Pushed from the Closet tab, whose navigation stack opens item details.
struct InsightsView: View {
    @Environment(\.dependencies) private var dependencies
    @Query(sort: \ItemRecord.name) private var records: [ItemRecord]
    @Query private var profiles: [StyleProfileRecord]
    @State private var model: InsightsModel?
    /// The suggested piece whose example outfits are showing.
    @State private var openGap: GapSuggestion?

    /// How many resting pieces to list before summarizing the rest.
    private static let restingLimit = 8

    var body: some View {
        let recordsByID = Dictionary(uniqueKeysWithValues: records.map { ($0.itemID, $0) })
        let hiddenCount = StyleSummary.hiddenOutfits(
            profiles.first?.profile ?? StyleProfile(),
            itemsByID: recordsByID.mapValues(\.item)
        ).count

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                switch model?.state {
                case let .analyzed(insights):
                    headline(insights)
                    gaps(insights, recordsByID: recordsByID)
                    hardToStyle(insights, recordsByID: recordsByID)
                    workhorses(insights, recordsByID: recordsByID)
                case .analyzing, .idle, nil:
                    HStack(spacing: 12) {
                        ProgressView().tint(Theme.terracotta)
                        Text("Trying every piece with everything else…")
                            .font(.callout)
                            .foregroundStyle(Theme.inkMuted)
                    }
                    .card()
                }
                resting
                taste(hiddenCount: hiddenCount)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 80)
        }
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
        .editorialCanvas()
        .sheet(item: $openGap) { gap in
            GapExamplesView(gap: gap, closetImage: { recordsByID[$0]?.cutout })
        }
        .task(id: records.map(\.itemID)) {
            let model = model ?? dependencies.makeInsightsModel()
            self.model = model
            await model.analyze(records.map(\.item))
        }
    }

    // MARK: Closet

    private func headline(_ insights: ClosetInsights) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(records.count) pieces, \(insights.totalLooks) looks")
                .font(Theme.display(30))
                .foregroundStyle(Theme.ink)
            Text("A look is a top and bottom (or a one-piece) with shoes that make a good outfit on some kind of day.")
                .font(.callout)
                .foregroundStyle(Theme.inkMuted)
        }
    }

    @ViewBuilder
    private func gaps(_ insights: ClosetInsights, recordsByID: [String: ItemRecord]) -> some View {
        SectionTitle(text: "Best next buy")
        if insights.gaps.isEmpty {
            Text("No staple would add an outfit you can't already put together. Nothing to buy.")
                .font(.callout)
                .foregroundStyle(Theme.inkMuted)
                .card()
        } else {
            Text("Pieces you don't own that would make the most new outfits with what you have. Tap one to see some.")
                .font(.callout)
                .foregroundStyle(Theme.inkMuted)
            ForEach(insights.gaps) { gap in
                GapCard(gap: gap, record: { recordsByID[$0] }, onOpen: { openGap = gap })
            }
        }
    }

    @ViewBuilder
    private func hardToStyle(_ insights: ClosetInsights, recordsByID: [String: ItemRecord]) -> some View {
        SectionTitle(text: "Hard to style")
        let hard = insights.hardToStyle.compactMap { recordsByID[$0] }
        if hard.isEmpty {
            Text("Every piece makes at least \(ClosetAnalyzer.fewLooks) looks. Nothing is hard to wear.")
                .font(.callout)
                .foregroundStyle(Theme.inkMuted)
                .card()
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("These clash with the rest of your closet on dress code or color.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.bottom, 6)
                ForEach(hard) { record in
                    ItemLinkRow(record: record, detail: Self.looksText(insights.looksByItem[record.itemID] ?? 0))
                }
            }
            .card()
        }
    }

    @ViewBuilder
    private func workhorses(_ insights: ClosetInsights, recordsByID: [String: ItemRecord]) -> some View {
        let top = insights.workhorses().compactMap { recordsByID[$0] }
        if !top.isEmpty {
            SectionTitle(text: "Easiest to style")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(top) { record in
                    ItemLinkRow(record: record, detail: Self.looksText(insights.looksByItem[record.itemID] ?? 0))
                }
            }
            .card()
        }
    }

    private static func looksText(_ count: Int) -> String {
        switch count {
        case 0: "No looks yet"
        case 1: "In 1 look"
        default: "In \(count) looks"
        }
    }

    // MARK: Wear

    @ViewBuilder
    private var resting: some View {
        let resting = InsightsModel.resting(records)
        if !resting.isEmpty {
            SectionTitle(text: "Resting in the closet")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(resting.prefix(Self.restingLimit)) { record in
                    ItemLinkRow(record: record, detail: Self.restingText(record))
                }
                if resting.count > Self.restingLimit {
                    Text("and \(resting.count - Self.restingLimit) more")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.top, 4)
                }
            }
            .card()
        }
    }

    private static func restingText(_ record: ItemRecord) -> String {
        // FitMe only knows what was logged here: "never worn" would be a claim about years it didn't see.
        guard let lastWorn = record.lastWorn else { return "No wears logged" }
        return "Last worn \(lastWorn.formatted(.relative(presentation: .named)))"
    }

    // MARK: Taste

    /// A summary of what FitMe thinks the user likes, and the way to Your style, where it's seen and changed.
    @ViewBuilder
    private func taste(hiddenCount: Int) -> some View {
        let profile = profiles.first?.profile ?? StyleProfile()
        SectionTitle(text: "Your style")
        NavigationLink(value: ClosetRoute.style) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What you like, and what FitMe learned").font(Theme.title(17)).foregroundStyle(Theme.ink)
                    Text(StyleSummary.line(for: profile, hiddenCount: hiddenCount))
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// An item with a one-line note, opening its detail screen.
private struct ItemLinkRow: View {
    let record: ItemRecord
    let detail: String

    var body: some View {
        NavigationLink(value: record.itemID) {
            HStack(spacing: 12) {
                ItemThumbnail(item: record.item, image: record.cutout, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.inkMuted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        InsightsView()
    }
    .environment(\.dependencies, .preview())
    .modelContainer(PreviewData.container)
}
#endif
