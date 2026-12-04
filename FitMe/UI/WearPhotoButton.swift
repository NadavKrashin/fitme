import os
import PhotosUI
import SwiftData
import SwiftUI

/// Under an outfit that was worn: keeps a photo of you in it, from the camera or the library, and afterwards
/// replaces or removes it.
struct WearPhotoButton: View {
    @Environment(\.modelContext) private var modelContext
    let entry: WearEntry
    @State private var isChoosingSource = false
    @State private var isTakingPhoto = false
    @State private var isPickingPhoto = false
    @State private var picked: PhotosPickerItem?
    @State private var isConfirmingRemoval = false
    @State private var problem: Problem?

    /// Why a photo wasn't kept or removed.
    private enum Problem {
        case unusable, notStored

        var title: String {
            switch self {
            case .unusable: "Couldn't use that photo"
            case .notStored: "Couldn't save the change"
            }
        }

        var message: String {
            switch self {
            case .unusable: "Try another one."
            case .notStored: "Your iPhone may be out of space. The photo is as it was."
            }
        }
    }

    var body: some View {
        control
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.terracotta)
            .confirmationDialog("A photo of you in this outfit", isPresented: $isChoosingSource) {
                if CameraPicker.isAvailable {
                    Button("Take a photo") { isTakingPhoto = true }
                }
                Button("Choose from library") { isPickingPhoto = true }
            } message: {
                Text("FitMe keeps it with what you wore and doesn't send it anywhere.")
            }
            .confirmationDialog("Remove this photo?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                Button("Remove photo", role: .destructive) {
                    entry.photoChanges += 1
                    store(nil)
                }
            } message: {
                Text("FitMe's copy is deleted. A photo in your library stays there.")
            }
            .photosPicker(isPresented: $isPickingPhoto, selection: $picked, matching: .images)
            .fullScreenCover(isPresented: $isTakingPhoto) {
                CameraPicker(
                    onPhoto: { image in keep { try await WearPhoto.prepared(image) } },
                    onFinish: { isTakingPhoto = false }
                )
                .ignoresSafeArea()
            }
            .onChange(of: picked) {
                guard let item = picked else { return }
                picked = nil
                keep {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw ImagePipelineError.unreadableImage
                    }
                    return try await WearPhoto.prepared(data)
                }
            }
            .alert(problem?.title ?? "", isPresented: isShowingProblem, presenting: problem) { _ in } message: {
                Text($0.message)
            }
    }

    private var isShowingProblem: Binding<Bool> {
        Binding(get: { problem != nil }, set: {
            if !$0 {
                problem = nil
            }
        })
    }

    @ViewBuilder private var control: some View {
        if entry.hasPhoto {
            Menu {
                Button("Replace photo", systemImage: "arrow.triangle.2.circlepath") { isChoosingSource = true }
                Button("Remove photo", systemImage: "trash", role: .destructive) { isConfirmingRemoval = true }
            } label: {
                Label("Your photo", systemImage: "photo")
            }
        } else {
            Button("Add a photo of you", systemImage: "camera") { isChoosingSource = true }
        }
    }

    /// Makes the photo ready and keeps it, unless something newer was asked meanwhile, here or on another card
    /// showing the same wear (`WearEntry.photoChanges`).
    private func keep(_ prepare: @escaping () async throws -> Data) {
        entry.photoChanges += 1
        let change = entry.photoChanges
        Task {
            do {
                let photo = try await prepare()
                guard change == entry.photoChanges else { return }
                store(photo)
            } catch {
                Logger.today.error("Couldn't prepare a wear photo: \(String(describing: error))")
                if change == entry.photoChanges {
                    problem = .unusable
                }
            }
        }
    }

    private func store(_ photo: Data?) {
        // The wear may have been taken back while the photo was on its way.
        guard !entry.isDeleted, entry.modelContext != nil else { return }
        do {
            try FeedbackRecorder(context: modelContext).setPhoto(photo, for: entry)
        } catch {
            Logger.today.error("Couldn't store a wear photo: \(String(describing: error))")
            problem = .notStored
        }
    }
}

/// Finds the wear a trip's plan logged for one of its outfits, for the card to show that wear's photo and its photo
/// control. By the id the plan kept; for an outfit worn before ids were kept, by the outfit and the moment (not the
/// day: the same outfit may also have been logged from Today that day, and that is another wear).
struct TripWearReader<Content: View>: View {
    @Query private var wears: [WearEntry]
    private let content: (WearEntry?) -> Content

    init(planned: PlannedOutfit, outfitID: String, @ViewBuilder content: @escaping (WearEntry?) -> Content) {
        self.content = content
        if let wearID = planned.wearID {
            _wears = Query(filter: #Predicate<WearEntry> { $0.wearID == wearID })
        } else {
            // A plan not worn yet has no moment; no wear is logged in the far past, so nothing is found.
            let wornOn = planned.wornOn ?? .distantPast
            _wears = Query(filter: #Predicate<WearEntry> { $0.outfitID == outfitID && $0.wornOn == wornOn })
        }
    }

    var body: some View {
        content(wears.first)
    }
}
