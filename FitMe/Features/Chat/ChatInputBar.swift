import SwiftUI

/// What the user writes next: a photo to attach, the text, and Send.
struct ChatInputBar: View {
    @Bindable var model: ChatModel
    var isWriting: FocusState<Bool>.Binding
    let onSend: () -> Void
    @State private var isChoosingPhoto = false

    private var canAttach: Bool {
        model.canSend
    }

    private var canSendDraft: Bool {
        model.canSend && model.hasDraftToSend
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let failure = model.failure, model.pending == nil {
                Text(failure.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.terracotta)
            }
            if model.isPreparingPhoto {
                // A library photo may be slow to arrive from iCloud: it can be called off meanwhile.
                HStack(spacing: 8) {
                    ProgressView()
                        .accessibilityLabel("Preparing the photo")
                    Button("Cancel photo", systemImage: "xmark.circle.fill") { model.removeAttachment() }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(Theme.inkMuted)
                        .frame(minWidth: 44, minHeight: 44)
                }
            } else if let preview = model.attachmentPreview {
                attached(preview)
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button { isChoosingPhoto = true } label: {
                    Image(systemName: "camera")
                        .font(.title3)
                        .foregroundStyle(canAttach ? Theme.terracotta : Theme.inkMuted.opacity(0.5))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Attach a photo")
                .disabled(!canAttach)
                // Anchored to this button, where the dialog appears.
                .chatPhotoSource(isPresented: $isChoosingPhoto, model: model)

                TextField("Ask the stylist", text: $model.draft, axis: .vertical)
                    .lineLimit(1 ... 5)
                    .focused(isWriting)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
                    .onChange(of: model.draft) {
                        if model.draft.count > ChatModel.maxLength {
                            model.draft = String(model.draft.prefix(ChatModel.maxLength))
                        }
                    }

                Button(action: onSend) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(canSendDraft ? Theme.terracotta : Theme.inkMuted.opacity(0.5))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Send")
                .disabled(!canSendDraft)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 10)
        .background(Theme.canvas)
    }

    private func attached(_ picture: UIImage) -> some View {
        HStack(spacing: 8) {
            Image(uiImage: picture)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .accessibilityLabel("Attached photo")
            Button("Remove photo", systemImage: "xmark.circle.fill") { model.removeAttachment() }
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(Theme.inkMuted)
        }
    }
}

extension View {
    /// Where a chat photo comes from, in the chat's words, attached to the model once prepared.
    func chatPhotoSource(isPresented: Binding<Bool>, model: ChatModel) -> some View {
        photoSource(
            isPresented: isPresented,
            title: "A photo of what you're wearing",
            message: "This photo is sent to Claude to answer you."
        ) { picked in
            Task { await model.attach { try await picked.prepared(shot: ChatPhoto.prepared, file: ChatPhoto.prepared) }
            }
        }
    }
}
