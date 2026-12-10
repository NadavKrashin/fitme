import FitEngine
import Foundation
import os
import SwiftData

// MARK: - Colors from studio photos kept before they counted

extension CaptureModel {
    /// One piece's studio photo, measured.
    private struct Measured {
        let id: String
        let studioCutout: Data
        let colors: [ItemColor]
    }

    /// Gives each piece whose studio photo was kept before its colors counted (a build before this one) the colors
    /// of that studio photo, once: the phone's photo may hold what was worn with the piece, and the studio photo shows
    /// it alone. A piece with a shop's photo, judged by its metal, or measured already is left alone. One that can't
    /// be measured stays as it is, and is looked at again at the next launch.
    func repairColorsFromStudioPhotos() async {
        do {
            let records = try context.fetch(FetchDescriptor<ItemRecord>())
            let drafts = try context.fetch(FetchDescriptor<CaptureDraft>())
            let unmeasured = records.compactMap { unmeasuredStudio(of: $0, id: $0.itemID) }
                + drafts.compactMap { unmeasuredStudio(of: $0, id: $0.draftID) }
            var measured: [Measured] = []
            for (id, studio) in unmeasured {
                let colors = await processor.colors(ofCutout: studio)
                if !colors.isEmpty {
                    measured.append(Measured(id: id, studioCutout: studio, colors: colors))
                }
            }
            // All written together, with nothing awaited in between: each write starts work wherever colors are
            // watched (Today's outfits), once per piece if they went one by one.
            var changed = false
            for piece in measured {
                // Looked up again by id: while it was measured, a draft may have been added to the closet (its
                // closet piece keeps the id), deleted, or given another photo.
                guard let holder = try StudioPhotoMaker.holder(id: piece.id, in: context),
                      unmeasuredStudio(of: holder, id: piece.id)?.studio == piece.studioCutout
                else { continue }
                holder.takeStudioColors(piece.colors)
                changed = true
            }
            guard changed else { return }
            try context.save()
        } catch {
            Logger.studio.error("Couldn't give pieces their studio photos' colors: \(String(describing: error))")
        }
    }

    /// The studio photo whose colors the piece doesn't have yet, if any.
    private func unmeasuredStudio(of piece: some StudioPhotoHolding, id: String) -> (id: String, studio: Data)? {
        guard piece.productURL == nil, piece.phoneColors == nil, !piece.isJudgedByMetal,
              let studio = piece.studioCutout
        else { return nil }
        return (id, studio)
    }
}
