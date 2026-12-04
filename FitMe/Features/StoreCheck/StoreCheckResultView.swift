import FitEngine
import SwiftData
import SwiftUI

/// What FitMe read, what it thinks, and outfits with the piece; then Bought it or Check another.
struct StoreCheckResultView: View {
    @Query private var records: [ItemRecord]
    let model: StoreCheckModel
    let piece: Item
    let cutout: Data
    let check: PurchaseCheck
    @State private var isEditing = false

    var body: some View {
        let verdict = StoreCheckVerdict(check)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                VStack(alignment: .leading, spacing: 8) {
                    Text(verdict.headline)
                        .font(Theme.title(24))
                        .foregroundStyle(Theme.ink)
                    ForEach(verdict.lines, id: \.self) { line in
                        Text(line)
                            .font(.callout)
                            .foregroundStyle(Theme.inkMuted)
                    }
                    if model.isRejudging {
                        ProgressView().tint(Theme.terracotta)
                    }
                }
                .card()
                .accessibilityElement(children: .combine)
                if case let .judged(fit) = check, !fit.examples.isEmpty {
                    SectionTitle(text: "Outfits with it")
                    ForEach(fit.examples, id: \.outfit.compositionID) { example in
                        GapExampleCard(example: example, image: image)
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) { actions }
        .sheet(isPresented: $isEditing) {
            StoreCheckEditor(piece: piece) { edited in
                let closet = records.map(\.item)
                Task { await model.edit(edited, closet: closet) }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ItemThumbnail(item: piece, image: cutout, size: 96)
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.readAs(piece))
                    .font(Theme.title(18))
                    .foregroundStyle(Theme.ink)
                if model.purchase != .added {
                    Button("Edit details") { isEditing = true }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.terracotta)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    /// "Navy wool overshirt · Layer over the top": what FitMe took the piece for.
    static func readAs(_ piece: Item) -> String {
        let name = piece.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? piece.category.role : "\(name) · \(piece.category.role)"
    }

    /// The piece's own cutout; the closet's for everything else.
    private func image(_ id: String) -> Data? {
        id == piece.id ? cutout : records.first { $0.itemID == id }?.cutout
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if let note = Self.note(model.purchase, isNamed: !piece.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                Text(note)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(model.purchase == .added ? Theme.sageInk : Theme.inkMuted)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button("Check another") { model.startOver() }
                    .buttonStyle(.pill(.quiet))
                Button("Bought it", action: model.buy)
                    .buttonStyle(.pill(.primary))
                    // While edited details are judged, the verdict on screen is still the last one's.
                    .disabled(model.purchase == .added || model.isRejudging
                        || piece.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 12)
        .background(Theme.canvas)
    }

    /// What Bought it did, or why it can't yet: a closet piece needs a name, as it does in the inbox.
    static func note(_ purchase: StoreCheckModel.Purchase, isNamed: Bool) -> String? {
        switch purchase {
        case .added: "Added to your closet"
        case .alreadyKept(.closet): "It's already in your closet."
        case .alreadyKept(.inbox): "It's already in your inbox, waiting to be added."
        case .failed: "Couldn't add it to your closet. Try again."
        case .notYet: isNamed ? nil : "Give it a name in Edit details to add it to your closet."
        }
    }
}

/// Fixing what FitMe read. Saving judges the piece again.
private struct StoreCheckEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editable: EditableItem
    let onSave: (Item) -> Void

    init(piece: Item, onSave: @escaping (Item) -> Void) {
        _editable = State(initialValue: EditableItem(piece))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                ItemEditorSections(item: $editable.item)
            }
            .editorialCanvas()
            .navigationTitle("Edit details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(editable.item)
                        dismiss()
                    }
                }
            }
        }
    }
}
