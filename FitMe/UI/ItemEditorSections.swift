import FitEngine
import SwiftUI

/// An item being edited. `Item ==` is identity (same id), so SwiftUI would see an edited item as unchanged and skip
/// redrawing; this is equal only when every field matches.
struct EditableItem: Equatable {
    var item: Item

    init(_ item: Item) {
        self.item = item
    }

    static func == (lhs: EditableItem, rhs: EditableItem) -> Bool {
        lhs.item.hasSameDetails(as: rhs.item)
    }
}

/// Form sections for editing an item's tags. Used when reviewing a new item and when editing an existing one.
struct ItemEditorSections: View {
    @Binding var item: Item

    var body: some View {
        Group {
            Section("Item") {
                LabeledContent("Name") {
                    TextField("Name", text: $item.name, prompt: Text("Navy crewneck sweater"))
                        .multilineTextAlignment(.trailing)
                }
                Picker("Category", selection: $item.category) {
                    ForEach(ItemCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Type") {
                    TextField("Type", text: subcategory, prompt: Text("e.g. chinos"))
                        .multilineTextAlignment(.trailing)
                }
            }

            Section("Look") {
                Picker("Pattern", selection: $item.pattern) {
                    ForEach(ItemPattern.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if item.category.hasFit {
                    fit
                }
                if item.category.isAdornment {
                    Picker("Metal", selection: $item.metal) {
                        Text("Not sure").tag(MetalTone?.none)
                        ForEach(MetalTone.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                }
                Toggle(isOn: $item.isStatement) {
                    Text("Statement piece")
                    Text("Draws the eye on its own. FitMe prefers one in an outfit, not two.")
                }
                // Not for metal: what a photo measures on it is a reflection, and its Metal says what it looks like.
                if !item.colors.isEmpty, !item.isJudgedByMetal {
                    LabeledContent("Colors") {
                        HStack(spacing: 4) {
                            ForEach(item.colors, id: \.hex) { color in
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .overlay(Circle().strokeBorder(.secondary.opacity(0.4)))
                                    .frame(width: 22, height: 22)
                                    .accessibilityLabel("\(color.hex), \(Int(color.proportion * 100)) percent")
                            }
                        }
                    }
                }
            }

            Section("When to wear") {
                // Words only: the numbers are the engine's, and "4 · Dressy" asked people to learn a scale.
                Picker("Dress code", selection: $item.formality) {
                    ForEach(1 ... 5, id: \.self) { Text(ScaleLabels.formality($0)).tag($0) }
                }
                Picker("Warmth", selection: $item.warmth) {
                    ForEach(1 ... 5, id: \.self) { Text(ScaleLabels.warmth($0)).tag($0) }
                }
                Picker("Fabric", selection: $item.fabric) {
                    Text("Unknown").tag(Fabric?.none)
                    ForEach(Fabric.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                Toggle("Water resistant", isOn: $item.waterResistant)
            }

            Section("Style") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(StyleTag.allCases, id: \.self) { tag in
                            ChipButton(title: tag.title, isOn: item.styleTags.contains(tag)) { toggle(tag) }
                        }
                    }
                }
            }
        }
        .editorialRow()
        .tint(Theme.terracotta)
    }

    /// In the open and one tap to change, not a menu: "Regular" is also what a piece gets when nobody looked, and a
    /// photo of a piece lying flat doesn't always show its cut.
    private var fit: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fit")
            Picker("Fit", selection: $item.fit) {
                ForEach(Fit.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(Self.fitNote(for: item.category))
                .font(.footnote)
                .foregroundStyle(Theme.inkMuted)
        }
    }

    /// The silhouette is judged between the top and the trousers, so only they are told about it.
    static func fitNote(for category: ItemCategory) -> String {
        let cut = "How it's cut to sit on you."
        return category == .top || category == .bottom
            ? cut + " FitMe balances a loose piece with a fitted one."
            : cut
    }

    private var subcategory: Binding<String> {
        Binding(
            get: { item.subcategory ?? "" },
            set: { item.subcategory = $0.isEmpty ? nil : $0 }
        )
    }

    private func toggle(_ tag: StyleTag) {
        if item.styleTags.contains(tag) {
            item.styleTags.remove(tag)
        } else {
            item.styleTags.insert(tag)
        }
    }
}

#if DEBUG
#Preview {
    @Previewable @State var item = PreviewData.items[0]
    Form { ItemEditorSections(item: $item) }
}
#endif
