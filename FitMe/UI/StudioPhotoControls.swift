import SwiftUI

/// A piece's studio photo, under its picture: a switch between it and the owner's photo once there is one, a note
/// while it's being made, and a way to make one when it failed or wasn't tried.
struct StudioPhotoControls: View {
    @Environment(AIConsentModel.self) private var consent
    @Environment(CaptureModel.self) private var capture
    let piece: any StudioPhotoHolding
    let place: Place
    let make: () async -> Void

    /// Where the piece is. A draft added to the closet before its studio photo finishes still gets it; the owner asked
    /// whether it does (2026-12-10, "Check if the studio photo works if i add to closet before it finishes loading"),
    /// so the draft's note says so.
    enum Place {
        case draft
        case closet

        var pendingNote: String {
            switch self {
            case .draft: "Making a studio photo… You can add this piece now. The photo will follow it into your closet."
            case .closet: "Making a studio photo…"
            }
        }
    }

    var body: some View {
        if piece.studioCutout != nil {
            Picker("Photo shown", selection: Binding(
                get: { piece.isShowingStudio },
                set: { capture.showStudio($0, for: piece) }
            )) {
                Text("Studio").tag(true)
                Text("Your photo").tag(false)
            }
            .pickerStyle(.segmented)
        } else if piece.studioState == .pending {
            HStack(spacing: 8) {
                ProgressView()
                Text(place.pendingNote)
            }
            .font(.footnote)
            .foregroundStyle(Theme.inkMuted)
            .frame(maxWidth: .infinity)
        } else if note != nil || offers {
            offer
        }
    }

    private var note: String? {
        piece.studioNote(canMake: capture.canMakeStudioPhotos)
    }

    private var offers: Bool {
        piece.offersStudioPhoto(canMake: capture.canMakeStudioPhotos)
    }

    /// Why there's no studio photo, when there's a reason to give (a close-up says so even with nothing to send), and
    /// a way to make one when there's something to draw from.
    private var offer: some View {
        VStack(spacing: 8) {
            if let note {
                // Clear of the row's rounded corners in the closet, which cut into a note of several lines.
                Text(note).padding(.horizontal, 12)
            }
            if offers {
                maker
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.inkMuted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// A way to make one: the button, or where to turn studio photos on.
    @ViewBuilder private var maker: some View {
        if consent.studioMaySend {
            Button("Make a studio photo") { Task { await make() } }
                .buttonStyle(.pill(.quiet))
        } else {
            // Off, never answered, or Claude off (the studio photo needs it): only Settings turns them on.
            Text("Studio photos are off. Turn them on in Settings.")
        }
    }
}
