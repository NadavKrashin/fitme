import FitEngine
import SwiftData
import SwiftUI

/// View and edit a closet item. Changes are saved when leaving the screen.
struct ItemDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(CaptureModel.self) private var capture
    let record: ItemRecord
    /// The item as edited so far. `item` reads it; `$editable.item` edits it.
    @State private var editable: EditableItem
    private var item: Item {
        editable.item
    }

    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @State private var isFindingOnline = false
    @State private var toast: Toast?
    @Query private var profiles: [StyleProfileRecord]

    init(record: ItemRecord) {
        self.record = record
        _editable = State(initialValue: EditableItem(record.item))
    }

    var body: some View {
        Form {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            // Its own row, below the photo it switches: a button in the header's row would never fire, since the
            // row gives its taps to "Outfits with this".
            Section {
                StudioPhotoControls(piece: record, place: .closet) { await capture.makeStudioPhoto(for: record) }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            // Its own row: a list gives a row's taps to the navigation link in it, so a button beside
            // "Outfits with this" never fires.
            Section { productMatch }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

            ItemEditorSections(item: $editable.item)

            Section {
                Toggle("Available (not in the laundry)", isOn: $editable.item.isAvailable)
                    .tint(Theme.terracotta)
                // On the button, not the form: the dialog opens from the view it's attached to.
                Button("Delete item", role: .destructive) { isConfirmingDelete = true }
                    .confirmationDialog(
                        "Delete \(item.name)?",
                        isPresented: $isConfirmingDelete,
                        titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            isDeleted = true
                            modelContext.delete(record)
                            dismiss()
                        }
                    }
            }
            .editorialRow()
        }
        .editorialCanvas()
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toast(toast) { toast = nil }
        .sheet(isPresented: $isFindingOnline) {
            FindOnlineView(
                brand: record.brand,
                itemDescription: item.name,
                wardrobe: profiles.first?.profile.preferences.wardrobe,
                apply: useProductPhoto
            )
        }
        .onDisappear {
            // `Item ==` compares ids only, so save unconditionally rather than diffing.
            if !isDeleted {
                record.applyEdits(item)
            }
        }
        // A studio photo kept while the screen is open brings its colors.
        .onChange(of: record.colors) { editable.item.colors = record.item.colors }
    }

    private var header: some View {
        VStack(spacing: 16) {
            ItemThumbnail(item: item, image: record.cutout, size: 240, isFramed: record.cutout == nil)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.photoTile, in: .rect(cornerRadius: Theme.cardRadius, style: .continuous))
            NavigationLink {
                OutfitsWithItemView(item: item)
            } label: {
                Label("Outfits with this", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.accent))
        }
    }

    private var productMatch: some View {
        ProductMatchCard(brand: record.brand, productURL: record.productURL) {
            // Keep edits made so far; the product's tags replace them only if the owner goes through with it.
            record.applyEdits(item)
            isFindingOnline = true
        }
    }

    private func useProductPhoto(_ photo: URL, from page: ProductPage) async throws {
        let change = try await capture.useProductPhoto(at: photo, from: page, for: record)
        editable.item = record.item
        toast = .productPhoto(from: page, isRetagged: change.taggingMessage == nil) {
            capture.restore(record, to: change.previous)
            editable.item = record.item
        }
    }
}
