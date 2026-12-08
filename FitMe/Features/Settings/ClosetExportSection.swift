import SwiftUI

/// "Export closet": FitMe β always, FitForMe on TestFlight installs only (see `ClosetExportVisibility`).
struct ClosetExportSection: View {
    let model: ClosetExportModel

    var body: some View {
        Section {
            Button {
                Task { await model.export() }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export closet")
                    Text("Makes a file with your whole closet and its photos, to move it to another copy of FitMe.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .disabled(model.isWorking)
            switch model.state {
            case let .working(fraction):
                ProgressView(value: fraction) {
                    Text("Making the file…").font(.footnote).foregroundStyle(Theme.inkMuted)
                }
                .tint(Theme.terracotta)
            case let .failed(message):
                Text(message).foregroundStyle(Theme.terracotta)
            case .idle, .ready:
                EmptyView()
            }
        }
    }
}

extension View {
    /// The share sheet for a finished closet file. On the screen rather than on the row: a sheet attached inside a
    /// Form row was closed again as soon as the list redrew.
    func closetExportSheet(_ model: ClosetExportModel?) -> some View {
        sheet(isPresented: Binding(
            get: { model?.readyFile != nil },
            set: {
                if !$0 {
                    model?.finishSharing()
                }
            }
        )) {
            if let model, let url = model.readyFile {
                ShareSheet(url: url, onFinish: model.finishSharing)
            }
        }
    }
}

#if DEBUG
#Preview {
    Form {
        ClosetExportSection(model: ClosetExportModel(container: PreviewData.container))
    }
}
#endif
