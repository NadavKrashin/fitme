import FitEngine
import SwiftData
import SwiftUI

/// The messages, oldest at the top, and the bar to write the next one.
struct ChatConversation: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(TemperatureUnitModel.self) private var temperatureUnit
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
    /// Whether, since the screen appeared, that height has shrunk or the conversation was touched: after that, more
    /// height is room given back, not the screen opening (see `ChatScroll.after`).
    @State private var hasSettled = false
    @State private var selection: OutfitSelection?
    @State private var toast: Toast?

    private static let bottom = "bottom"
    static let starters = ["What should I wear today?", "Something smart casual for dinner"]

    private var scrollState: ChatScroll.State {
        ChatScroll.State(
            messageCount: model.messages.count,
            lastMessage: model.messages.last?.messageID,
            lastIsAnswer: model.messages.last?.author == .stylist,
            isWaiting: model.isWaiting,
            failure: model.pendingFailure,
            viewport: viewport
        )
    }

    /// Built when a message is sent, so it carries the closet, taste and temperature scale as they are then.
    private var brief: ChatBrief {
        let profile = profiles.first?.profile ?? StyleProfile()
        return ChatBrief(
            closet: records.map(\.item),
            preferences: profile.preferences,
            temperatureFeel: profile.temperatureFeel,
            temperatureUnit: temperatureUnit.unit,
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
                    // hasn't laid out yet (outfit cards are tall), so scrolling to a new answer landed past it.
                    VStack(alignment: .leading, spacing: 18) {
                        if model.messages.isEmpty {
                            intro
                        }
                        ForEach(model.messages) { message in
                            ChatMessageRow(message: message) { stored in
                                outfitCard(stored, closet: closet, image: { recordsByID[$0]?.cutout })
                            }
                            .id(message.messageID)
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
                // Not `.interactively`: following the finger, the keyboard changed the room on every frame, each
                // change scrolled to the end under the finger, and the keyboard was left stuck half-way.
                .scrollDismissesKeyboard(.immediately)
                // A tap on the conversation puts the keyboard down too, for a conversation too short to drag. Its
                // buttons still work: the gesture runs beside theirs.
                .simultaneousGesture(TapGesture().onEnded {
                    isWriting = false
                    hasSettled = true
                })
                // A drag settles the screen too: someone reading an older message isn't sent to the end when a photo
                // is removed from the bar. Beside the scroll view's own pan, so the scroll still works.
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in
                    if !hasSettled {
                        hasSettled = true
                    }
                })
                .onChange(of: scrollState) { old, new in
                    let scroll = ChatScroll.after(old, new, hasSettled: hasSettled)
                    if new.viewport < old.viewport, old.viewport > 0 {
                        hasSettled = true
                    }
                    switch scroll {
                    case .stay:
                        break
                    case let .toEnd(animated):
                        withAnimation(animated ? .default : nil) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
                    case let .toAnswer(id):
                        withAnimation { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
            // Above the bar, over the conversation.
            .toast(toast) { toast = nil }
            ChatInputBar(model: model, isWriting: $isWriting) {
                // The answer is long, with tall cards: the keyboard goes down so it can be read.
                if model.canSend, model.hasDraftToSend {
                    isWriting = false
                }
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
                Button(starter) {
                    isWriting = false
                    Task { await model.send(starter, photos: [], brief: brief) }
                }
                .buttonStyle(.pill(.quiet))
                .disabled(!model.canSend)
            }
            // The source dialog is anchored to the button that opens it.
            Button("Send a photo of what I'm wearing") { isChoosingStarterPhoto = true }
                .buttonStyle(.pill(.quiet))
                .disabled(!model.canAttach)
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
                    Button("Retry") {
                        isWriting = false
                        Task { await model.retry(brief: brief) }
                    }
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
                wardrobe: profiles.first?.profile.preferences.wardrobe,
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
