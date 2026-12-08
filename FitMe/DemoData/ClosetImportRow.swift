#if STAGING
import SwiftUI

/// "Import a closet file", beside "Load demo closet": a closet exported from FitForMe (or another FitMe β) replaces
/// this app's at the next launch, after a yes.
struct ClosetImportRow: View {
    @State private var model = ClosetImportModel()
    @State private var isPicking = false
    @State private var isAsking = false

    var body: some View {
        Group {
            switch model.state {
            case .pending:
                pendingRow
            default:
                importButton
            }
            if let note = model.lastImportNote {
                Text(note).foregroundStyle(Theme.terracotta)
            }
            if case let .failed(message) = model.state {
                Text(message).foregroundStyle(Theme.terracotta)
            }
        }
        .onChange(of: model.isConfirming) { _, isConfirming in
            isAsking = isConfirming
        }
        .onChange(of: isAsking) { _, isAsking in
            // Closed without an answer (a tap outside it): a no. On the next turn, so a button's own action, which
            // may come after the dialog closes, has run first.
            guard !isAsking else { return }
            Task { @MainActor in
                if model.isConfirming {
                    model.cancel()
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [ClosetFile.type]) { result in
            if case let .success(file) = result {
                Task { await model.check(file) }
            }
        }
    }

    private var importButton: some View {
        Button {
            isPicking = true
        } label: {
            HStack {
                Text("Import a closet file")
                if model.state == .checking {
                    Spacer()
                    ProgressView().accessibilityLabel("Checking the file")
                }
            }
        }
        .disabled(model.state == .checking)
        .confirmationDialog(
            "Replace this app's closet?",
            isPresented: $isAsking,
            titleVisibility: .visible
        ) {
            Button("Replace closet", role: .destructive, action: model.confirm)
            Button("Cancel", role: .cancel, action: model.cancel)
        } message: {
            Text("Everything in FitMe β's closet is replaced by the file's. This can't be undone.")
        }
    }

    /// Two rows: in one, a tap on the words would also press the button.
    @ViewBuilder private var pendingRow: some View {
        Text("Close FitMe β and open it again to finish.")
        Button("Cancel import", role: .destructive, action: model.cancel)
    }
}
#endif
