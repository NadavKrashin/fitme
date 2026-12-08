import FitEngine
import Foundation
import Observation
import os
import SwiftData
import UIKit

/// The stylist chat's one conversation: what's stored, what's sent, and what's waiting. One message at a time: while
/// one waits for its answer, or failed and is still there, nothing else is sent.
@MainActor
@Observable
final class ChatModel {
    /// The most a message may say; the screen stops typing here.
    static let maxLength = 2000
    /// The earlier exchanges sent with a message.
    static let historyLength = 10

    /// The conversation, oldest first.
    private(set) var messages: [ChatMessage] = []
    private(set) var isWaiting = false
    /// Why the last send, retry or photo didn't work; nil once something newer is under way.
    private(set) var failure: ChatFailure?
    /// What the user is writing. Kept here, not on the screen: it stays until the message is stored, and goes with
    /// the conversation on "New chat".
    var draft = ""
    /// The photo ready to go with the next message.
    private(set) var attachment: Data?
    /// The attachment decoded once, for the composer to show: decoding it on every keystroke is slow.
    private(set) var attachmentPreview: UIImage?
    private(set) var isPreparingPhoto = false

    private let context: ModelContext
    private let stylist: any StylistChat
    private let consent: AIConsentModel
    private let now: () -> Date
    /// Counts conversations: "New chat" raises it, so an answer or a photo that arrives for a cleared one is dropped.
    private var conversation = 0
    /// Counts what was asked of the attachment: a photo still being prepared when another was chosen, or it was
    /// removed, is dropped.
    private var attachmentRequest = 0
    /// The request for the turn on its way, so "New chat" can stop it before a deleted message is sent.
    private var turnInFlight: Task<ChatReply, any Error>?

    init(
        context: ModelContext,
        stylist: any StylistChat,
        consent: AIConsentModel,
        now: @escaping () -> Date = { .now }
    ) {
        self.context = context
        self.stylist = stylist
        self.consent = consent
        self.now = now
        reload()
    }

    /// The user's last message, when it has no answer and none is on its way: it failed, or the app closed while it
    /// waited. It can be sent again or removed.
    var pending: ChatMessage? {
        guard !isWaiting, let last = messages.last, last.author == .user else { return nil }
        return last
    }

    /// What to say under the pending message.
    var pendingFailure: ChatFailure? {
        pending.map { _ in failure ?? .notSent }
    }

    /// Not while a photo is being prepared: the message would go with the photo it replaces, or none.
    var canSend: Bool {
        consent.chatMaySend && !isWaiting && pending == nil && !isPreparingPhoto
    }

    var hasDraftToSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachment != nil
    }

    /// Whether Retry is offered: there's a pending message, and sending it again can help.
    var canRetry: Bool {
        consent.chatMaySend && pendingFailure?.canRetry == true
    }

    // MARK: Sending

    /// Sends what's written, with the attachment. Both are cleared once the message is stored, and only then: a
    /// message that couldn't be stored is still there to send.
    func sendDraft(brief: ChatBrief) async {
        await send(draft, photo: attachment, brief: brief) {
            draft = ""
            removeAttachment()
        }
    }

    /// Stores the user's message, then asks the stylist. `text` is trimmed and cut at `maxLength`; `photo` is one
    /// prepared by `ChatPhoto`. `onStored` runs once the message is kept, before the stylist is asked.
    func send(_ text: String, photo: Data?, brief: ChatBrief, onStored: () -> Void = {}) async {
        let words = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard canSend, !words.isEmpty || photo != nil else { return }
        let message = ChatMessage(order: nextOrder, author: .user, text: words, photo: photo, createdAt: now())
        context.insert(message)
        guard save() else { return }
        onStored()
        reload()
        await ask(about: message, brief: brief)
    }

    /// Sends the pending message again, as it is: it isn't stored twice. With the closet as it is now. Not when the
    /// same message would fail the same way (`ChatFailure.canRetry`).
    func retry(brief: ChatBrief) async {
        guard canRetry, let message = pending else { return }
        await ask(about: message, brief: brief)
    }

    func removePending() {
        guard let message = pending else { return }
        context.delete(message)
        failure = nil
        _ = save()
        reload()
    }

    /// "New chat": deletes every message and its photo. An answer still on its way is dropped when it arrives.
    func clear() {
        turnInFlight?.cancel()
        turnInFlight = nil
        conversation += 1
        isWaiting = false
        failure = nil
        draft = ""
        removeAttachment()
        for message in messages {
            context.delete(message)
        }
        _ = save()
        reload()
    }

    private func ask(about message: ChatMessage, brief: ChatBrief) async {
        let asked = conversation
        isWaiting = true
        failure = nil
        let history = Self.history(before: message, in: messages)
        let ordered = ChatBrief(
            closet: Self.ordered(brief.closet),
            preferences: brief.preferences,
            temperatureFeel: brief.temperatureFeel,
            temperatureUnit: brief.temperatureUnit,
            weather: brief.weather,
            today: brief.today
        )
        let (text, photo, stylist) = (message.text, message.photo, stylist)
        let turn = Task { try await stylist.reply(to: text, photo: photo, history: history, brief: ordered) }
        turnInFlight = turn
        do {
            let reply = try await turn.value
            guard asked == conversation else { return }
            turnInFlight = nil
            store(reply, to: message)
        } catch {
            // Cancelled by "New chat": the conversation is gone, and there's nothing to show.
            guard asked == conversation else { return }
            turnInFlight = nil
            Logger.chat.error("The stylist didn't answer: \(String(describing: error))")
            if case let StylistChatError.unreadableAnswer(reason) = error {
                // Holds no content, so it can be read on a device, where the line above shows as <private>.
                Logger.chat.error("Unreadable answer: \(reason.summary, privacy: .public)")
            }
            failure = ChatFailure(error)
        }
        isWaiting = false
    }

    /// The answer, and the photo's description on the message it answers. If they can't be stored, the message is
    /// left pending and says so: an answer that won't be there next time isn't shown.
    private func store(_ reply: ChatReply, to message: ChatMessage) {
        let answer = ChatMessage(order: nextOrder, author: .stylist, text: reply.text, createdAt: now())
        answer.outfits = reply.outfits.map(StoredChatOutfit.init)
        message.photoDescription = reply.photoDescription
        context.insert(answer)
        guard save() else { return }
        reload()
    }

    // MARK: The photo

    /// Prepares a photo to attach. One that is ready after another was chosen, the attachment was removed, or the
    /// conversation was cleared, is dropped.
    func attach(_ prepare: @escaping @MainActor () async throws -> Data) async {
        attachmentRequest += 1
        let request = attachmentRequest
        isPreparingPhoto = true
        failure = nil
        do {
            let photo = try await prepare()
            guard request == attachmentRequest else { return }
            attachment = photo
            attachmentPreview = UIImage(data: photo)
        } catch {
            guard request == attachmentRequest else { return }
            Logger.chat.error("Couldn't prepare a chat photo: \(String(describing: error))")
            failure = ChatFailure(error)
        }
        isPreparingPhoto = false
    }

    func removeAttachment() {
        attachmentRequest += 1
        attachment = nil
        attachmentPreview = nil
        isPreparingPhoto = false
    }

    // MARK: What the stylist is told

    /// The closet in a stable order, so a piece keeps its number from one message to the next: by category as an
    /// outfit is layered, then by name.
    static func ordered(_ closet: [Item]) -> [Item] {
        closet.sorted {
            ($0.category.layerOrder, $0.name, $0.id) < ($1.category.layerOrder, $1.name, $1.id)
        }
    }

    /// The completed exchanges before `message`, oldest first, the last `historyLength`, as text. A photo is sent
    /// once: afterwards its message reads as the stylist's description of it.
    static func history(before message: ChatMessage, in messages: [ChatMessage]) -> [ChatExchange] {
        let earlier = messages.filter { $0.order < message.order }
        let exchanges = earlier.indices.dropLast().compactMap { index -> ChatExchange? in
            let (user, answer) = (earlier[index], earlier[index + 1])
            guard user.author == .user, answer.author == .stylist else { return nil }
            return ChatExchange(user: said(by: user), stylist: said(by: answer))
        }
        return Array(exchanges.suffix(historyLength))
    }

    private static func said(by message: ChatMessage) -> String {
        switch message.author {
        case .user:
            let text = message.text.isEmpty ? ChatExchange.photoOnlyText : message.text
            guard message.photo != nil else { return text }
            return text + "\n" + (message.photoDescription.map { "[Photo: \($0)]" } ?? "[Photo]")
        case .stylist:
            let outfits = message.outfits.map { outfit in
                let occasion = outfit.occasionValue?.title ?? outfit.occasion
                return "Outfit (\(occasion)): \(outfit.names.joined(separator: ", ")). \(outfit.why)"
            }
            return ([message.text] + outfits).joined(separator: "\n")
        }
    }

    /// An outfit shown earlier, from the closet as it is now. Nil when a piece was deleted or isn't available, or
    /// when the outfit no longer holds together: a piece edited since (shoes retagged as an accessory) would be
    /// left out of it silently.
    static func outfit(_ stored: StoredChatOutfit, in closet: [Item]) -> Outfit? {
        let byID = Dictionary(closet.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pieces = stored.itemIDs.compactMap { byID[$0] }
        guard !pieces.isEmpty, pieces.count == stored.itemIDs.count, pieces.allSatisfy(\.isAvailable) else {
            return nil
        }
        let outfit = Outfit(items: pieces)
        guard outfit.allItems.count == pieces.count, Rules.compositionViolations(of: outfit).isEmpty else {
            return nil
        }
        return outfit
    }

    // MARK: Storage

    private var nextOrder: Int {
        (messages.last?.order ?? -1) + 1
    }

    private func reload() {
        do {
            messages = try context.fetch(FetchDescriptor<ChatMessage>(sortBy: [SortDescriptor(\.order)]))
        } catch {
            Logger.chat.error("Couldn't read the conversation: \(String(describing: error))")
            messages = []
        }
    }

    /// Saves, or puts back what was there and says so.
    private func save() -> Bool {
        do {
            try context.save()
            return true
        } catch {
            Logger.chat.error("Couldn't save the conversation: \(String(describing: error))")
            context.rollback()
            failure = .notSaved
            reload()
            return false
        }
    }
}
