import FitEngine
import SwiftData
import SwiftUI

/// New photos waiting to become closet items: shows processing progress, failures, and leads into review.
struct InboxView: View {
    /// No setup asked of anyone (Nadav: "just post a simple photo without any planning"). True with studio photos off
    /// too: the phone still evens out the light and lifts the piece off what it lies on.
    static let photoTip = "One piece per photo. FitMe cleans up the light and background."

    @Environment(CaptureModel.self) private var capture
    @Environment(AIConsentModel.self) private var consent
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CaptureDraft.createdAt) private var drafts: [CaptureDraft]
    @State private var path: [String] = []
    @State private var isConfirmingAcceptAll = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if capture.importing > 0 {
                    HStack(spacing: 12) {
                        ProgressView().frame(width: 56, height: 56)
                        Text("Importing \(capture.importing) photo\(capture.importing == 1 ? "" : "s")…")
                    }
                }
                if let note = capture.lastImportNote {
                    Text(note).font(.footnote).foregroundStyle(Theme.inkMuted)
                }
                ForEach(drafts) { draft in
                    if draft.status == .processing {
                        DraftRow(draft: draft)
                    } else {
                        NavigationLink(value: draft.draftID) { DraftRow(draft: draft) }
                    }
                }
                .onDelete { offsets in offsets.map { drafts[$0] }.forEach(capture.discard) }
                .editorialRow()

                Section {} footer: { Text(Self.photoTip) }
            }
            .overlay {
                if drafts.isEmpty, capture.importing == 0 {
                    ContentUnavailableView(
                        "All caught up",
                        systemImage: "tray",
                        description: Text("New photos show up here.")
                    )
                }
            }
            .editorialCanvas()
            // Asked the first time photos come in. Photos tagged meanwhile wait, and are sent once it's a yes. The
            // sheet
            // can't be swiped away (`StudioConsentView` disables it) and "Not now" is an answer, so the question closes
            // only by being answered, as Claude's and the chat's do.
            .sheet(isPresented: .constant(isAskingStudio)) {
                StudioConsentView { allowed in
                    consent.answerStudio(allowed: allowed)
                    if allowed {
                        Task { await capture.makeWaitingStudioPhotos() }
                    }
                }
            }
            .navigationTitle("Photos to review")
            .navigationDestination(for: String.self) { id in
                if let draft = drafts.first(where: { $0.draftID == id }) {
                    DraftReviewView(draft: draft) { showNext(after: id) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // With photos still waiting, closing isn't being done: they aren't in the closet yet.
                    Button(drafts.isEmpty && capture.importing == 0 ? "Done" : "Finish later") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    // On the button, not the screen: the dialog opens from the view it's attached to.
                    Button(Self.addAllTitle(readyDrafts.count)) { isConfirmingAcceptAll = true }
                        .disabled(readyDrafts.isEmpty)
                        .confirmationDialog(
                            "Add \(readyDrafts.count) \(readyDrafts.count == 1 ? "item" : "items") with the "
                                + "details FitMe filled in?",
                            isPresented: $isConfirmingAcceptAll,
                            titleVisibility: .visible
                        ) {
                            Button("Add to closet") {
                                readyDrafts.forEach { capture.confirm($0, as: $0.proposedItem) }
                            }
                        } message: {
                            Text("You can still edit any item from the closet later.")
                        }
                }
            }
        }
    }

    /// "Add 3 ready items": the photos whose details are filled in, added without opening each.
    static func addAllTitle(_ ready: Int) -> String {
        ready == 0 ? "Add ready items" : "Add \(ready) ready \(ready == 1 ? "item" : "items")"
    }

    private var isAskingStudio: Bool {
        consent.shouldAskStudio && capture.canMakeStudioPhotos && (!drafts.isEmpty || capture.importing > 0)
    }

    private var readyDrafts: [CaptureDraft] {
        drafts.filter { $0.status == .ready }
    }

    /// After reviewing one draft, go straight to the next reviewable one.
    private func showNext(after id: String) {
        let next = drafts.first { $0.draftID != id && $0.status != .processing }
        path = next.map { [$0.draftID] } ?? []
    }
}

private struct DraftRow: View {
    @Environment(CaptureModel.self) private var capture
    let draft: CaptureDraft

    var body: some View {
        HStack(spacing: 12) {
            if draft.status == .processing {
                ProgressView()
                    .frame(width: 56, height: 56)
            } else {
                ItemThumbnail(item: draft.proposedItem, image: draft.cutout)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(draft.status == .failed ? .red : .secondary)
            }
            Spacer(minLength: 0)
            if draft.status == .failed {
                Button("Retry") { Task { await capture.retry(draft) } }
                    .buttonStyle(.pill(.quiet))
            }
        }
    }

    private var title: String {
        switch draft.status {
        case .processing: "Processing…"
        case .ready: draft.proposedItem.name
        case .failed: "Add details"
        }
    }

    private var subtitle: String {
        switch draft.status {
        // Says nothing of filling in details: with AI off, FitMe doesn't.
        case .processing: "Preparing the photo"
        case .ready: "Ready to check and add"
        case .failed: draft.errorMessage ?? "Something went wrong."
        }
    }
}

/// Review one new item: check the suggested tags, fix anything wrong, add it to the closet.
struct DraftReviewView: View {
    @Environment(CaptureModel.self) private var capture
    let draft: CaptureDraft
    let onFinished: () -> Void
    /// The item as edited so far. `item` reads it; `$editable.item` edits it.
    @State private var editable: EditableItem
    private var item: Item {
        editable.item
    }

    @State private var isFindingOnline = false
    @State private var toast: Toast?
    @Query private var profiles: [StyleProfileRecord]

    init(draft: CaptureDraft, onFinished: @escaping () -> Void) {
        self.draft = draft
        self.onFinished = onFinished
        _editable = State(initialValue: EditableItem(draft.proposedItem))
    }

    var body: some View {
        Form {
            Section {
                ItemThumbnail(item: item, image: draft.cutout, size: 220)
                    .frame(maxWidth: .infinity)
                StudioPhotoControls(piece: draft) { await capture.makeStudioPhoto(for: draft) }
                if let error = draft.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(Theme.terracotta)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            Section {
                ProductMatchCard(brand: draft.brand, productURL: draft.productURL) { isFindingOnline = true }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            ItemEditorSections(item: $editable.item)
        }
        .editorialCanvas()
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Discard", role: .destructive) {
                    capture.discard(draft)
                    onFinished()
                }
                .buttonStyle(.pill(.quiet))
                Button("Add to closet") {
                    capture.confirm(draft, as: item)
                    onFinished()
                }
                .buttonStyle(.pill(.primary))
                .disabled(item.name.trimmingCharacters(in: .whitespaces).isEmpty)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 12)
            .background(Theme.canvas)
        }
        .toast(toast) { toast = nil }
        .sheet(isPresented: $isFindingOnline) {
            FindOnlineView(
                brand: draft.brand,
                itemDescription: item.name,
                wardrobe: profiles.first?.profile.preferences.wardrobe,
                apply: useProductPhoto
            )
        }
    }

    private func useProductPhoto(_ photo: URL, from page: ProductPage) async throws {
        let edited = item
        let change = try await capture.useProductPhoto(at: photo, from: page, for: draft)
        let isRetagged = change.taggingMessage == nil
        editable.item = isRetagged ? draft.proposedItem : edited.keepingEdits(over: draft.proposedItem)
        toast = .productPhoto(from: page, isRetagged: isRetagged) {
            capture.restore(draft, to: change.previous)
            editable.item = edited
        }
    }
}
