import FitEngine
import SwiftUI

/// The styles someone can lean to, as a list that says what each one means. Bare names like "Boho" and "Edgy" ask
/// the user to already know.
struct StyleChoicesView: View {
    @Binding var preferences: StylePreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Read once: the binding fetches what is stored each time it is asked.
        let current = preferences
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.note(for: current))
                        .font(.callout)
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.bottom, 8)
                    ForEach(StylePreferences.styleChoices, id: \.self) { style in
                        row(style, current)
                        Divider().overlay(Theme.line)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.vertical, 12)
            }
            .navigationTitle("Styles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .editorialCanvas()
        }
    }

    private func row(_ style: StyleTag, _ current: StylePreferences) -> some View {
        let isOn = current.styles.contains(style)
        let canTap = Self.canTap(style, in: current)
        return Button {
            preferences.toggle(style)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title)
                        .font(.body.weight(isOn ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                    Text(style.meaning)
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.terracotta : Theme.line)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .contentShape(.rect)
            .opacity(canTap ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!canTap)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A chosen style can always be taken off; another can be added while there is room.
    static func canTap(_ style: StyleTag, in preferences: StylePreferences) -> Bool {
        preferences.styles.contains(style) || preferences.styles.count < StylePreferences.maxStyles
    }

    static func note(for preferences: StylePreferences) -> String {
        preferences.styles.count < StylePreferences.maxStyles
            ? "Choose up to \(StylePreferences.maxStyles) you lean to."
            : "Take one off to choose another."
    }
}

#if DEBUG
#Preview {
    @Previewable @State var preferences = StylePreferences(styles: [.minimal])
    StyleChoicesView(preferences: $preferences)
}
#endif
