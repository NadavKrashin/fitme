import FitEngine
import SwiftUI

/// Picks several closet pieces at once, grouped by category.
struct ItemPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// Shown above the grid: what picking a piece does.
    let note: String
    let items: [Item]
    let recordsByID: [String: ItemRecord]
    /// The confirm button's title for a number of picked pieces.
    let confirmTitle: (Int) -> String
    let onConfirm: (Set<String>) -> Void
    private let initial: Set<String>
    @State private var selection: Set<String>

    init(
        title: String,
        note: String,
        items: [Item],
        recordsByID: [String: ItemRecord],
        selection: Set<String> = [],
        confirmTitle: @escaping (Int) -> String,
        onConfirm: @escaping (Set<String>) -> Void
    ) {
        self.title = title
        self.note = note
        self.items = items
        self.recordsByID = recordsByID
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        initial = selection
        _selection = State(initialValue: selection)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(Theme.inkMuted)
                    ForEach(ItemCategory.allCases, id: \.self) { category in
                        let pieces = items.filter { $0.category == category }.sorted { $0.name < $1.name }
                        if !pieces.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(category.title.uppercased())
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.inkMuted)
                                ItemSelectionGrid(items: pieces, recordsByID: recordsByID, selection: $selection)
                            }
                        }
                    }
                }
                .padding(Theme.gutter)
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("Nothing else in your closet", systemImage: "tshirt")
                }
            }
            .editorialCanvas()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onConfirm(selection)
                    dismiss()
                } label: {
                    Text(confirmTitle(selection.count)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill(.accent))
                .disabled(selection == initial)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
                // Opaque, so the last row's names never show through the button while it's disabled.
                .background(Theme.canvas)
            }
        }
    }
}

#if DEBUG
#Preview {
    ItemPickerSheet(
        title: "Add to the bag",
        note: "Tap everything you want to add.",
        items: PreviewData.items,
        recordsByID: [:],
        confirmTitle: { $0 == 0 ? "Add" : "Add \($0)" },
        onConfirm: { _ in }
    )
    .environment(\.dependencies, .preview())
}
#endif
