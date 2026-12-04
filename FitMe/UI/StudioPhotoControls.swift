import SwiftUI

/// A piece's studio photo, under its picture: a switch between it and the owner's photo once there is one, a note
/// while it's being made, and a way to make one when it failed or wasn't tried.
struct StudioPhotoControls: View {
    @Environment(AIConsentModel.self) private var consent
    @Environment(CaptureModel.self) private var capture
    let piece: any StudioPhotoHolding
    let make: () async -> Void
    @State private var isAsking = false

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
                Text("Making a studio photo…")
            }
            .font(.footnote)
            .foregroundStyle(Theme.inkMuted)
            .frame(maxWidth: .infinity)
        } else if capture.canMakeStudioPhotos, piece.studioSource != nil,
                  piece.studioState == nil || piece.studioState == .failed {
            offer
        }
    }

    private var offer: some View {
        VStack(spacing: 8) {
            if piece.studioState == .failed {
                Text("Couldn't make a studio photo. Your photo is kept.")
            }
            // Off, or Claude off (the studio photo needs it): only Settings turns them on.
            if consent.studioConsent == .declined || !consent.isAllowed {
                Text("Studio photos are off. Turn them on in Settings.")
            } else {
                Button("Make a studio photo") {
                    if consent.studioMaySend {
                        Task { await make() }
                    } else {
                        isAsking = true
                    }
                }
                .buttonStyle(.pill(.quiet))
                // On the button, not the screen: the sheet opens from the view it's attached to.
                .sheet(isPresented: $isAsking) {
                    StudioConsentView { allowed in
                        consent.answerStudio(allowed: allowed)
                        isAsking = false
                        if allowed {
                            Task { await make() }
                        }
                    }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.inkMuted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}
