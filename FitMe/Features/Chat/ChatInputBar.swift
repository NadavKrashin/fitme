import SwiftUI

/// What the user writes next: photos to attach, the text, and Send.
struct ChatInputBar: View {
    @Bindable var model: ChatModel
    var isWriting: FocusState<Bool>.Binding
    let onSend: () -> Void
    @State private var isChoosingPhoto = false

    private var canAttach: Bool {
        model.canAttach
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
            if !model.attachments.isEmpty {
                attachedPhotos
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button { isChoosingPhoto = true } label: {
                    Image(systemName: "camera")
                        .font(.title3)
                        .foregroundStyle(canAttach ? Theme.terracotta : Theme.inkMuted.opacity(0.5))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Attach a photo")
                .accessibilityHint(
                    model
                        .photosLeft == 0 ? "\(ChatModel.maxPhotos) photos are attached, the most a message can carry." :
                        ""
                )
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

    /// The photos in the order picked, each with its own remove button on its corner. One still preparing (a library
    /// photo may be slow to arrive from iCloud) shows progress and can be called off meanwhile.
    private var attachedPhotos: some View {
        let count = model.attachments.count
        return HStack(spacing: 12) {
            ForEach(Array(model.attachments.enumerated()), id: \.element.id) { index, attachment in
                let place = count > 1 ? " \(index + 1) of \(count)" : ""
                Group {
                    if attachment.photo == nil {
                        ProgressView()
                            .accessibilityLabel("Preparing photo\(place)")
                    } else if let preview = attachment.preview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .accessibilityLabel("Attached photo\(place)")
                    }
                }
                .frame(width: 56, height: 56)
                .background(Theme.card)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button("Remove photo\(place)", systemImage: "xmark.circle.fill") {
                        model.removeAttachment(attachment.id)
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(Theme.inkMuted, Theme.canvas)
                    // A full-size target centred on the corner, so the photo itself stays in view.
                    .frame(width: 44, height: 44)
                    .offset(x: 16, y: -16)
                }
            }
        }
        // Room for the buttons that stand out of the corners.
        .padding(.top, 14)
        .padding(.trailing, 14)
    }
}

extension View {
    /// Where chat photos come from, in the chat's words: from the library as many as the message has room for, in
    /// the order tapped, attached to the model once prepared.
    func chatPhotoSource(isPresented: Binding<Bool>, model: ChatModel) -> some View {
        photoSource(
            isPresented: isPresented,
            title: "Photos of what you're wearing",
            message: "The photos you attach are sent to Claude to answer you.",
            upTo: model.photosLeft
        ) { picked in
            Task {
                await model.attach(picked.map { photo in
                    { try await photo.prepared(shot: ChatPhoto.prepared, file: ChatPhoto.prepared) }
                })
            }
        }
    }
}
