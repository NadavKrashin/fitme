import FitEngine
import SwiftData
import SwiftUI

/// The messages, oldest at the top, and the bar to write the next one.
struct ChatConversation: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var model: ChatModel
    let weather: Weather?
    @Query private var records: [ItemRecord]
    @Query private var profiles: [StyleProfileRecord]
    @Query private var savedOutfits: [SavedOutfit]
    @Query(sort: \WearEntry.wornOn, order: .reverse) private var wears: [WearEntry]
    @State private var isChoosingStarterPhoto = false
    @FocusState private var isWriting: Bool
    /// The height the conversation has to show in.
    @State private var viewport: CGFloat = 0
    @State private var selection: OutfitSelection?
    @State private var toast: Toast?

    private static let bottom = "bottom"
    static let starters = ["What should I wear today?", "Something smart casual for dinner"]

    private var brief: ChatBrief {
        let profile = profiles.first?.profile ?? StyleProfile()
        return ChatBrief(
            closet: records.map(\.item),
            preferences: profile.preferences,
            temperatureFeel: profile.temperatureFeel,
            weather: weather,
            today: .now
        )
    }

    var body: some View {
        let recordsByID = Dictionary(records.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })
        let closet = records.map(\.item)

        // The bar sits below the conversation, not over it as an inset: the scroll view then ends where the bar
        // starts from its first layout, so its end is never placed under the bar.
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    // A plain stack: a conversation is tens of rows, and a lazy one estimates the height of rows it
                    // hasn't
                    // laid out yet (outfit cards are tall), so scrolling to the end of a new answer landed past it.
                    VStack(alignment: .leading, spacing: 18) {
                        if model.messages.isEmpty {
                            intro
                        }
                        ForEach(model.messages) { message in
                            ChatMessageRow(message: message) { stored in
                                outfitCard(stored, closet: closet, image: { recordsByID[$0]?.cutout })
                            }
                            if message == model.pending, let failure = model.pendingFailure {
                                pendingFailure(failure)
                            }
                        }
                        if model.isWaiting {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("The stylist is thinking…")
                                    .font(.callout)
                                    .foregroundStyle(Theme.inkMuted)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Color.clear.frame(height: 1).id(Self.bottom)
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.vertical, 16)
                }
                .defaultScrollAnchor(.bottom)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { viewport = $0 }
                .scrollDismissesKeyboard(.interactively)
                // One place decides: an answer changes the messages and the waiting row in the same update, and two
                // scrolls started at once left the view at a wrong offset.
                .onChange(of: ScrollEnd(model: model, viewport: viewport)) { old, new in
                    if new.hasNewRows(since: old) {
                        withAnimation { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                    } else {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
            }
            // Above the bar, over the conversation.
            .toast(toast) { toast = nil }
            ChatInputBar(model: model, isWriting: $isWriting) {
                Task { await model.sendDraft(brief: brief) }
            }
        }
        .sheet(item: $selection) { OutfitDetailView(outfit: $0.outfit, occasion: $0.occasion) }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask for an outfit, or send a photo of what you're wearing.")
                .foregroundStyle(Theme.ink)
            ForEach(Self.starters, id: \.self) { starter in
                Button(starter) { Task { await model.send(starter, photo: nil, brief: brief) } }
                    .buttonStyle(.pill(.quiet))
                    .disabled(!model.canSend)
            }
            // The source dialog is anchored to the button that opens it.
            Button("Send a photo of what I'm wearing") { isChoosingStarterPhoto = true }
                .buttonStyle(.pill(.quiet))
                .disabled(!model.canSend)
                .chatPhotoSource(isPresented: $isChoosingStarterPhoto, model: model)
        }
        .card()
    }

    private func pendingFailure(_ failure: ChatFailure) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text(failure.message)
                .font(.footnote)
                .foregroundStyle(Theme.terracotta)
                .multilineTextAlignment(.trailing)
            HStack(spacing: 16) {
                Button("Remove") { model.removePending() }
                    .foregroundStyle(Theme.inkMuted)
                // Only where sending it again can help: the month's chats used up, or a refusal, would fail again.
                if model.canRetry {
                    Button("Retry") { Task { await model.retry(brief: brief) } }
                        .foregroundStyle(Theme.terracotta)
                }
            }
            .font(.footnote.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// A card for an outfit the stylist showed, from the closet as it is now; a quiet line when a piece is gone.
    @ViewBuilder
    private func outfitCard(
        _ stored: StoredChatOutfit,
        closet: [Item],
        image: @escaping (String) -> Data?
    ) -> some View {
        if let outfit = ChatModel.outfit(stored, in: closet) {
            ChatOutfitCard(
                outfit: outfit,
                occasion: stored.occasionValue ?? .casual,
                why: stored.why,
                image: image,
                isSaved: savedOutfits.contains { $0.outfitID == outfit.id },
                wornToday: wears.first { $0.outfitID == outfit.id && Calendar.current.isDateInToday($0.wornOn) },
                recorder: FeedbackRecorder(context: modelContext),
                toast: $toast,
                onOpen: { selection = OutfitSelection(outfit: outfit, occasion: stored.occasionValue) }
            )
        } else {
            Text("This outfit used pieces that aren't in your closet now.")
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
        }
    }
}

/// What moves the end of the conversation: a message stored, the stylist starting or stopping to think, a failure
/// line appearing, or the room for the conversation changing (the tab bar hiding as the screen opens, the keyboard
/// opening or closing).
private struct ScrollEnd: Equatable {
    let messages: Int
    let isWaiting: Bool
    let failure: ChatFailure?
    let viewport: CGFloat

    @MainActor
    init(model: ChatModel, viewport: CGFloat) {
        messages = model.messages.count
        isWaiting = model.isWaiting
        failure = model.pendingFailure
        self.viewport = viewport
    }

    /// A row came or went: worth animating. A change of room alone is followed as it happens.
    func hasNewRows(since old: ScrollEnd) -> Bool {
        messages != old.messages || isWaiting != old.isWaiting || failure != old.failure
    }
}
