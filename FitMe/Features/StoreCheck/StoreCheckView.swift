import FitEngine
import os
import PhotosUI
import SwiftData
import SwiftUI

/// "Before you buy", opened from the Closet's "+": a photo of a piece in a shop, and how it would go with the
/// closet. Nothing is kept unless the piece is bought. Opened from a trip ("Bought something"), a piece bought goes
/// in its bag too; from the Closet while a trip is on, a button offers to put it there.
struct StoreCheckView: View {
    @Environment(\.dependencies) private var dependencies
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppNavigation.self) private var navigation
    @Query private var records: [ItemRecord]
    @Query(sort: \TripRecord.startDate) private var trips: [TripRecord]
    @Query private var profiles: [StyleProfileRecord]
    /// The trip it was opened from.
    var trip: TripModel?
    @State private var model: StoreCheckModel?
    @State private var isTakingPhoto = false
    @State private var isPickingPhoto = false
    @State private var picked: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .editorialCanvas()
            .navigationTitle("Before you buy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task {
            if model == nil {
                let model = dependencies.makeStoreCheckModel(context: modelContext)
                model.tripBag = tripBag
                model.wardrobe = wardrobe
                self.model = model
            }
        }
        // Each check reads it when it starts, so Check another judges by the choice made since.
        .onChange(of: wardrobe) { model?.wardrobe = wardrobe }
        // Closed with the button or by swiping down: what's on its way is dropped.
        .onDisappear { model?.cancel() }
        .photosPicker(isPresented: $isPickingPhoto, selection: $picked, matching: .images)
        .fullScreenCover(isPresented: $isTakingPhoto) {
            CameraPicker(onPhoto: { check(.shot($0)) }, onFinish: { isTakingPhoto = false })
                .ignoresSafeArea()
        }
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            check(.library(item))
        }
    }

    private var closet: [Item] {
        records.map(\.item)
    }

    /// Whose clothes the closet holds, as chosen on Your style.
    private var wardrobe: Wardrobe? {
        profiles.first?.profile.preferences.wardrobe
    }

    /// The trip it was opened from, or else the trip on now, as Today finds it.
    private var tripBag: StoreCheckModel.TripBag? {
        if let trip {
            return StoreCheckModel.TripBag(name: "your bag", joinsWithPurchase: true) { trip.addBought($0) }
        }
        guard let ongoing = trips.first(where: { $0.details.phase() == .ongoing }) else { return nil }
        let (dependencies, context) = (dependencies, modelContext)
        return StoreCheckModel.TripBag(name: "your \(ongoing.name) bag", joinsWithPurchase: false) { itemID in
            dependencies.makeTripModel(ongoing, context: context).addBought(itemID)
        }
    }

    @ViewBuilder
    private func content(_ model: StoreCheckModel) -> some View {
        switch model.step {
        case .choosing:
            start
        case .preparing:
            working("Cutting out the piece…", model: model)
        case .reading:
            working("Reading what it is…", model: model)
        case .judging:
            working("Trying it with your closet…", model: model)
        case .unreadablePhoto:
            unreadable(model)
        case let .notRead(notRead):
            unread(notRead, model: model)
        case .fillingIn:
            if let piece = model.blankPiece, let photo = model.photo {
                StoreCheckFillInView(piece: piece, cutout: photo.processed.cutoutPNG) { filled in
                    Task { await model.judgeFilledIn(filled, closet: closet) }
                }
            }
        case let .judged(check):
            if let piece = model.piece, let photo = model.photo {
                StoreCheckResultView(model: model, piece: piece, cutout: photo.processed.cutoutPNG, check: check)
            }
        }
    }

    // MARK: Start

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "storefront")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.terracotta)
                    .accessibilityHidden(true)
                Text("See how a piece goes with your closet before you buy it.")
                    .font(Theme.title(22))
                    .foregroundStyle(Theme.ink)
                photoButtons
                Text("The photo is sent to Claude to read the item. FitMe keeps nothing unless you tap Bought it.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
            }
            .card(padding: 22)
            .padding(Theme.gutter)
        }
    }

    @ViewBuilder
    private var photoButtons: some View {
        if CameraPicker.isAvailable, dependencies.camera.access != .denied {
            Button { isTakingPhoto = true } label: {
                Label("Take a photo", systemImage: "camera")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.accent))
        } else if CameraPicker.isAvailable {
            VStack(alignment: .leading, spacing: 8) {
                Text("FitMe can't use the camera. Allow it in Settings, or choose a photo from your library.")
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.terracotta)
            }
        }
        Button { isPickingPhoto = true } label: {
            Label("Choose from library", systemImage: "photo.on.rectangle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.pill(.quiet))
    }

    private func check(_ photo: PickedPhoto) {
        guard let model else { return }
        let closet = closet
        Task {
            await model.check({ try await photo.prepared(shot: Self.encoded, file: Self.asPicked) }, closet: closet)
        }
    }

    /// A camera shot as the bytes a library photo would be: what's hashed, read and kept.
    @concurrent
    private static func encoded(_ shot: UIImage) async throws -> Data {
        guard let data = shot.jpegData(compressionQuality: 0.9) else { throw ImagePipelineError.encodingFailed }
        return data
    }

    /// A library photo is read as it was picked, so the same file is recognized as one already added.
    private nonisolated static func asPicked(_ file: Data) async -> Data {
        file
    }

    // MARK: Working and failures

    private func working(_ message: String, model: StoreCheckModel) -> some View {
        VStack(spacing: 16) {
            if let cutout = model.photo?.processed.cutoutPNG, let piece = model.piece ?? model.blankPiece {
                ItemThumbnail(item: piece, image: cutout, size: 160)
            }
            HStack(spacing: 12) {
                ProgressView().tint(Theme.terracotta)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted)
            }
            Button("Cancel") { model.startOver() }
                .buttonStyle(.pill(.quiet))
        }
        .padding(Theme.gutter)
    }

    private func unreadable(_ model: StoreCheckModel) -> some View {
        VStack(spacing: 16) {
            Text(ProductImportError.unreadablePhoto.userMessage)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.ink)
            Button("Choose another photo") { model.startOver() }
                .buttonStyle(.pill(.primary))
        }
        .padding(Theme.gutter)
    }

    private func unread(_ notRead: StoreCheckModel.NotRead, model: StoreCheckModel) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if let cutout = model.photo?.processed.cutoutPNG, let piece = model.blankPiece {
                    ItemThumbnail(item: piece, image: cutout, size: 160)
                }
                Text(notRead.message)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink)
                Button("Fill in yourself") { model.fillIn() }
                    .buttonStyle(.pill(.primary))
                if notRead.canRetry {
                    Button("Try again") { Task { await model.readAgain(closet: closet) } }
                        .buttonStyle(.pill(.quiet))
                }
                if notRead.opensSettings {
                    // Settings is a tab behind this sheet: the check closes to get there.
                    Button("Open Settings") {
                        dismiss()
                        navigation.tab = .settings
                    }
                    .buttonStyle(.pill(.quiet))
                }
                Button("Check another") { model.startOver() }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.terracotta)
            }
            .padding(Theme.gutter)
        }
    }
}

#if DEBUG
#Preview {
    StoreCheckView()
        .environment(\.dependencies, .preview())
        .environment(AppNavigation())
        .modelContainer(PreviewData.container)
}
#endif
