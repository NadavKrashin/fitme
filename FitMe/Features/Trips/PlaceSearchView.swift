import FitEngine
import SwiftData
import SwiftUI

struct PlaceSearchView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(\.dismiss) private var dismiss
    let onPick: (Place) -> Void
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var message: String?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        NavigationStack {
            List(results, id: \.self) { place in
                Button {
                    onPick(place)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).foregroundStyle(Theme.ink)
                        Text(place.detail).font(.caption).foregroundStyle(Theme.inkMuted)
                    }
                }
                .editorialRow()
            }
            .overlay {
                if let message {
                    ContentUnavailableView(message, systemImage: "magnifyingglass")
                }
            }
            .safeAreaInset(edge: .top) { searchField }
            .editorialCanvas()
            .navigationTitle("Add a city")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { isSearchFocused = true }
            .task(id: query) { await search() }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkMuted)
            TextField("City", text: $query)
                .focused($isSearchFocused)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.card, in: .capsule)
        .overlay(Capsule().strokeBorder(Theme.line))
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 8)
    }

    private func search() async {
        do {
            try await Task.sleep(for: .milliseconds(300)) // wait for typing to pause
            results = try await dependencies.places.places(matching: query)
            message = results.isEmpty && query.count >= 2 ? "No cities match \"\(query)\"" : nil
        } catch is CancellationError {
            // A newer query replaced this one.
        } catch {
            message = "Couldn't search. Check your connection."
        }
    }
}
