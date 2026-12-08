import FitEngine
import SwiftUI

/// The stylist chat, pushed from Today: ask for an outfit, or send a photo of what you're wearing.
struct ChatView: View {
    @Environment(ChatModel.self) private var model
    @Environment(AIConsentModel.self) private var consent
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    /// Today's weather, when FitMe has a forecast.
    let weather: Weather?

    var body: some View {
        Group {
            if !consent.isAllowed {
                off("Claude is off. Turn it on in Settings to chat with the stylist.")
            } else if consent.chatConsent == .declined {
                off("The stylist chat is off. You can allow it in Settings.")
            } else {
                ChatConversation(model: model, weather: weather)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .editorialCanvas()
        .navigationTitle("Stylist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if consent.chatMaySend, !model.messages.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    DeleteConversationButton(kind: .newChat, model: model)
                }
            }
        }
        .sheet(isPresented: .constant(consent.isAllowed && consent.isChatQuestionOpen)) {
            ChatConsentView { allowed in
                consent.answerChat(allowed: allowed)
                if !allowed {
                    dismiss()
                }
            }
        }
    }

    /// Why there's no conversation, and the way to change it. A conversation kept from before can still be deleted:
    /// it's on the phone whatever the permissions say.
    private func off(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 34))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
            Button("Open Settings") { navigation.tab = .settings }
                .buttonStyle(.pill(.primary))
            if !model.messages.isEmpty {
                DeleteConversationButton(kind: .delete, model: model)
                    .buttonStyle(.pill(.quiet))
            }
            // A delete that couldn't be saved leaves the conversation as it was, and says why.
            if let failure = model.failure {
                Text(failure.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.terracotta)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, Theme.gutter)
    }
}

/// Deletes the conversation and its photos, after asking. The question is anchored to the button.
private struct DeleteConversationButton: View {
    /// "New chat" where the chat can be used; "Delete the conversation" where it can't, and there's no new one to
    /// start.
    enum Kind {
        case newChat, delete

        var title: String {
            switch self {
            case .newChat: "New chat"
            case .delete: "Delete the conversation"
            }
        }

        var question: String {
            switch self {
            case .newChat: "Start a new chat?"
            case .delete: "Delete the conversation?"
            }
        }

        var confirm: String {
            switch self {
            case .newChat: "Start a new chat"
            case .delete: "Delete"
            }
        }
    }

    let kind: Kind
    let model: ChatModel
    @State private var isConfirming = false

    var body: some View {
        Button(kind.title) { isConfirming = true }
            .confirmationDialog(kind.question, isPresented: $isConfirming, titleVisibility: .visible) {
                Button(kind.confirm, role: .destructive) { model.clear() }
            } message: {
                Text("This conversation and its photos are deleted from FitMe.")
            }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        ChatView(weather: Weather(feelsLikeC: 14, precipitationChance: 0.2))
    }
    .environment(\.dependencies, .preview())
    .environment(PreviewData.chatModel)
    .environment(AIConsentModel(store: PreviewConsent()))
    .environment(PreviewData.temperatureUnit)
    .environment(AppNavigation())
    .modelContainer(PreviewData.container)
}
#endif
