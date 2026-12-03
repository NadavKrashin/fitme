import FitEngine
import SwiftData
import SwiftUI

/// What FitMe thinks you like, in your hands: the taste you tell it, what it learned from your reactions (each
/// pairing removable), and the outfits you hid (each can come back).
struct StyleView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [StyleProfileRecord]
    @Query(sort: \ItemRecord.name) private var records: [ItemRecord]
    @Query(sort: \SavedOutfit.savedAt, order: .reverse) private var saved: [SavedOutfit]
    @Query(sort: \WearEntry.wornOn, order: .reverse) private var wears: [WearEntry]
    @State private var isConfirmingReset = false
    @State private var toast: Toast?
    /// Fits chosen on "Set the fit of your pieces". Held here so a save that failed as that screen closed can
    /// still be said.
    @State private var fitEdits = PieceFits()

    private var profile: StyleProfile {
        profiles.first?.profile ?? StyleProfile()
    }

    private var recorder: FeedbackRecorder {
        FeedbackRecorder(context: modelContext)
    }

    var body: some View {
        let profile = profile
        let recordsByID = Dictionary(records.map { ($0.itemID, $0) }) { first, _ in first }
        let itemsByID = recordsByID.mapValues(\.item)
        let image: (String) -> Data? = { recordsByID[$0]?.cutout }
        let hidden = StyleSummary.hiddenOutfits(profile, itemsByID: itemsByID)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                Text("FitMe orders outfits by style rules, by what you tell it here, and by what it learns from "
                    + "your ♥, ✕ and \"Wear this\".")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
                told(profile, closet: Array(itemsByID.values))
                learned(profile, itemsByID: itemsByID, image: image)
                hiddenOutfits(hidden, image: image)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 80)
        }
        .navigationTitle("Your style")
        .navigationBarTitleDisplayMode(.inline)
        .editorialCanvas()
        .toast(toast) { toast = nil }
        .onChange(of: fitEdits.failedSaves) {
            toast = Toast(symbol: "exclamationmark.triangle", message: "Couldn't save the fits. Try again.")
        }
    }

    // MARK: What you told FitMe

    @ViewBuilder
    private func told(_ profile: StyleProfile, closet: [Item]) -> some View {
        let fits = StyleSummary.fitCounts(in: closet)
        SectionTitle(text: "What you told FitMe")
        VStack(alignment: .leading, spacing: 16) {
            StylePreferencesEditor(
                preferences: Binding(get: { profile.preferences }, set: { recorder.setPreferences($0) }),
                pieceCounts: StyleSummary.pieceCounts(in: closet),
                fitCounts: fits
            )
            if let hint = StyleSummary.fitHint(profile.preferences.fit, counts: fits) {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Theme.terracotta)
            }
            if fits.total > 0 {
                NavigationLink {
                    PieceFitsView(edits: fitEdits)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set the fit of your pieces")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.terracotta)
                            Text("\(fits.regular) of \(fits.total) pieces are marked Regular")
                                .font(.footnote)
                                .foregroundStyle(Theme.inkMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.inkMuted)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Text("These move outfits up or down the list. A color you avoid can still appear when your closet has "
                + "little else for the day.")
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
        }
        .card()
    }

    // MARK: What FitMe learned

    @ViewBuilder
    private func learned(
        _ profile: StyleProfile,
        itemsByID: [String: Item],
        image: @escaping (String) -> Data?
    ) -> some View {
        let pairings = profile.colorPairings(on: .now)
        let mine = saved.map(\.itemIDs) + wears.map(\.itemIDs)
        SectionTitle(text: "What FitMe learned")
        VStack(alignment: .leading, spacing: 16) {
            if profile.isEmpty {
                Text("Nothing yet. React to suggestions on Today: ♥ to save, ✕ to hide, and Wear this.")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
            } else {
                Text(Self.learnedLine(profile, pairings: pairings.liked.count + pairings.disliked.count))
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
                ForEach([("Ranked higher", pairings.liked), ("Ranked lower", pairings.disliked)], id: \.0) { group in
                    if !group.1.isEmpty {
                        Text(group.0.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.inkMuted)
                        ForEach(group.1) { pairing in
                            PairingRow(
                                pairing: pairing,
                                examples: StyleSummary.outfits(
                                    showing: pairing,
                                    profile: profile,
                                    among: mine,
                                    itemsByID: itemsByID
                                ),
                                image: image
                            ) {
                                recorder.forget(pairing)
                                toast = Toast(symbol: "minus.circle", message: "Removed. FitMe no longer counts it.")
                            }
                        }
                    }
                }
                forgetEverything
            }
        }
        .card()
    }

    /// "From your reactions to 32 pairings of pieces. 3 color pairings stand out."
    static func learnedLine(_ profile: StyleProfile, pairings: Int) -> String {
        let pieces = profile.pairAffinity.count
        let first = "From your reactions to \(pieces) pairing\(pieces == 1 ? "" : "s") of pieces."
        switch pairings {
        case 0: return first + " No color pairing stands out yet."
        case 1: return first + " One color pairing stands out."
        default: return first + " \(pairings) color pairings stand out."
        }
    }

    private var forgetEverything: some View {
        // On the button, not the screen: the dialog opens from the view it's attached to.
        Button("Forget what FitMe learned") { isConfirmingReset = true }
            .buttonStyle(.pill(.quiet))
            .confirmationDialog(
                "Forget what FitMe learned?",
                isPresented: $isConfirmingReset,
                titleVisibility: .visible
            ) {
                Button("Forget", role: .destructive) {
                    recorder.resetLearning()
                    toast = Toast(symbol: "arrow.counterclockwise", message: "FitMe starts fresh")
                }
            } message: {
                Text("Everything learned from your reactions goes, and outfits you hid can be suggested again. What "
                    + "you told FitMe, your saved outfits and your wear history stay.")
            }
    }

    // MARK: Hidden outfits

    @ViewBuilder
    private func hiddenOutfits(
        _ hidden: [StyleSummary.HiddenOutfit],
        image: @escaping (String) -> Data?
    ) -> some View {
        SectionTitle(text: "Hidden outfits")
        VStack(alignment: .leading, spacing: 14) {
            if hidden.isEmpty {
                Text("Outfits you hide with ✕ on Today are listed here, so you can bring one back.")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
            } else {
                ForEach(hidden) { entry in
                    HStack(alignment: .center, spacing: 14) {
                        OutfitCollage(outfit: entry.outfit, image: image, height: 110)
                            .frame(width: 130)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(OutfitCard.title(for: entry.outfit))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(3)
                            Button("Bring back", systemImage: "arrow.uturn.backward") {
                                recorder.bringBack(hiddenAs: entry.id)
                                toast = Toast(symbol: "eye", message: "Back. FitMe can suggest it again.")
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.terracotta)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .card()
    }
}

/// One learned color pairing: its two colors, a Remove, and a couple of the user's outfits in those colors.
private struct PairingRow: View {
    let pairing: ColorPairing
    let examples: [Outfit]
    let image: (String) -> Data?
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: -6) {
                    swatch(pairing.first)
                    swatch(pairing.second)
                }
                .accessibilityHidden(true)
                Text(StyleView.pairingText(pairing.first, pairing.second))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Button("Remove", action: onRemove)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.terracotta)
                    .accessibilityLabel("Remove \(StyleView.pairingText(pairing.first, pairing.second))")
            }
            if !examples.isEmpty {
                Text("Yours in these colors")
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted)
                HStack(spacing: 10) {
                    ForEach(examples) { outfit in
                        OutfitCollage(outfit: outfit, image: image, height: 90)
                            .frame(width: 120)
                    }
                }
            }
        }
    }

    private func swatch(_ family: ColorFamily) -> some View {
        Circle()
            .fill(family.swatch)
            .frame(width: 26, height: 26)
            .overlay { Circle().strokeBorder(Theme.line, lineWidth: 1) }
    }
}

extension StyleView {
    /// "Navy with white", or "Dark grey on dark grey" for one color head to toe.
    static func pairingText(_ first: ColorFamily, _ second: ColorFamily) -> String {
        first == second ? "\(first.title) on \(first.name)" : "\(first.title) with \(second.name)"
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        StyleView()
    }
    .environment(\.dependencies, .preview())
    .modelContainer(PreviewData.container)
}
#endif
