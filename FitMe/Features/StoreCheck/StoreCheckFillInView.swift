import FitEngine
import SwiftUI

/// Claude couldn't read the piece: say what it is, then the rest of its details, and it's judged like a piece Claude
/// read. What kind of piece it is comes first, and is asked for: a blank piece starts as a top, which would judge a
/// pair of shoes as one.
struct StoreCheckFillInView: View {
    let cutout: Data
    let onCheck: (Item) -> Void
    @State private var editable: EditableItem
    @State private var hasChosenKind = false

    init(piece: Item, cutout: Data, onCheck: @escaping (Item) -> Void) {
        self.cutout = cutout
        self.onCheck = onCheck
        _editable = State(initialValue: EditableItem(piece))
    }

    var body: some View {
        Form {
            Section {
                ItemThumbnail(item: editable.item, image: cutout, size: 160)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if hasChosenKind {
                ItemEditorSections(item: $editable.item)
            } else {
                Section("What is it?") {
                    ForEach(ItemCategory.allCases, id: \.self) { category in
                        Button(category.role) {
                            editable.item.category = category
                            hasChosenKind = true
                        }
                        .foregroundStyle(Theme.ink)
                    }
                }
                .editorialRow()
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button("See how it goes") { onCheck(editable.item) }
                .buttonStyle(.pill(.primary))
                .disabled(!hasChosenKind)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
                .background(Theme.canvas)
        }
    }
}

#if DEBUG
#Preview {
    StoreCheckFillInView(piece: ItemTags.blank.item(id: "preview", colors: []), cutout: Data()) { _ in }
        .environment(\.dependencies, .preview())
}
#endif
