import DeviceCheck
import FitEngine
import Foundation
import os
import SwiftData

/// Studio photos for new pieces: sends each piece's photo to be redrawn, checks what comes back, and puts it on the
/// draft, or on the closet piece the draft became while it was being drawn. A drawing for a photo that changed since
/// (discarded, retried, or replaced with a shop's photo) is dropped.
@MainActor
final class StudioPhotoMaker {
    /// Drawings in flight at once, across every import, retry and backfill: each takes several seconds, and the proxy
    /// counts them per day.
    static let concurrency = 3

    private let renderer: (any StudioRendering)?
    private let consent: any AIConsentStoring
    private let processor: any PhotoProcessing
    private let context: ModelContext
    /// Jobs asked for and not landed yet, as `key(id:fingerprint:)`: queued or being drawn.
    private var unfinished: Set<String> = []
    /// One limit for every drawing, whoever asked for it.
    private let slots = StudioSlots(count: concurrency)
    /// The draft or closet piece with an id: nil when there's none, throwing when it couldn't be looked up.
    private let find: (String) throws -> (any StudioPhotoHolding)?

    /// - Parameters:
    ///   - renderer: Nil when this build has no way to make studio photos.
    ///   - lookUp: Finds a draft or closet piece by id; by default in `context`. Tests pass one that fails.
    init(
        renderer: (any StudioRendering)?,
        consent: any AIConsentStoring,
        processor: any PhotoProcessing,
        context: ModelContext,
        lookUp: ((String) throws -> (any StudioPhotoHolding)?)? = nil
    ) {
        self.renderer = renderer
        self.consent = consent
        self.processor = processor
        self.context = context
        find = lookUp ?? { id in try Self.holder(id: id, in: context) }
    }

    var isAvailable: Bool {
        renderer != nil
    }

    struct Job: Sendable {
        /// The draft's id, which the closet piece keeps when it's added.
        let id: String
        let request: StudioRequest
        let fingerprint: String
        /// What the drawing's colors are compared with, for the log.
        let reference: StudioReference
        /// The source is the photo cropped around the piece: it's looked at for faces before it's sent.
        let isCrop: Bool
    }

    struct Outcome: Sendable {
        let id: String
        let fingerprint: String
        /// Nil when no studio photo came of it.
        let cutout: Data?
        /// A crop the face detector didn't clear: it was never sent, and may never be.
        var mayNotBeSent = false
        /// Why no studio photo came of it, when the app can tell.
        var failure: StudioFailure?
    }

    /// Marks the piece pending and says what to draw, when it has something to draw from and the owner allowed studio
    /// photos. Otherwise the piece stays as it is: not tried, or with nothing to draw from. The caller saves, and
    /// decides when: a close-up (`.tooClose`) only when the owner taps Make a studio photo.
    func job(
        for holder: some StudioPhotoHolding,
        id: String,
        category: ItemCategory?,
        name: String?,
        colors: [ItemColor]
    ) -> Job? {
        guard renderer != nil, consent.studioMaySend, holder.studioState != .pending,
              let source = holder.studioSource
        else { return nil }
        holder.studioState = .pending
        holder.studioFailure = nil
        let fingerprint = CaptureModel.fingerprint(of: source)
        unfinished.insert(Self.key(id: id, fingerprint: fingerprint))
        let prepared = StudioRequest.prepared(
            from: StudioSource(
                image: source,
                isCrop: holder.studioSourceIsCrop == true,
                phoneCutout: holder.phoneCutout,
                neckline: holder.neckline
            ),
            category: category,
            name: name,
            colors: colors,
            stillWanted: { [weak self] in await self?.isWanted(id: id, fingerprint: fingerprint) ?? false }
        )
        return Job(
            id: id,
            request: prepared.request,
            fingerprint: fingerprint,
            reference: prepared.reference,
            isCrop: holder.studioSourceIsCrop == true
        )
    }

    /// Whether a queued job is still wanted, right before it starts: its photo may have been discarded or replaced
    /// while it waited for a free slot, and then nothing is sent. A job that isn't is finished here.
    func mayStart(_ job: Job) -> Bool {
        switch lookUp(job.id) {
        case let .found(holder) where isCurrent(holder, for: job.fingerprint):
            return true
        case .failed:
            // Not known to be gone: the job stays unfinished, and the piece pending until the next launch settles it.
            return false
        case .found, .gone:
            unfinished.remove(Self.key(id: job.id, fingerprint: job.fingerprint))
            Logger.studio.info("A queued studio photo's photo changed or is gone; not sent")
            return false
        }
    }

    /// Whether the piece still wants this drawing, asked again right before each send (`StudioRequest.stillWanted`).
    private func isWanted(id: String, fingerprint: String) -> Bool {
        guard case let .found(holder) = lookUp(id) else { return false }
        return isCurrent(holder, for: fingerprint)
    }

    /// After Undo: "pending" put back with no job on its way for it (its drawing came back while it held another
    /// photo, and was dropped) would wait forever; it's a failure that can be tried again instead.
    func settleRestored(_ holder: some StudioPhotoHolding, id: String) {
        guard holder.studioState == .pending else { return }
        let fingerprint = holder.studioSource.map(CaptureModel.fingerprint(of:))
        if fingerprint.map({ !unfinished.contains(Self.key(id: id, fingerprint: $0)) }) ?? true {
            holder.failStudio(.interrupted)
        }
    }

    /// Draws each job, and puts each result where it belongs.
    func draw(_ jobs: [Job]) async {
        await withTaskGroup(of: Outcome?.self) { group in
            for job in jobs {
                group.addTask { await self.draw(job) }
            }
            for await outcome in group {
                if let outcome {
                    land(outcome)
                }
            }
        }
    }

    /// One job's drawing, once a shared slot is free, if it's still wanted then (its photo may have been discarded or
    /// replaced while it waited). Nil when it isn't, or this build can't draw. Every drawing goes through here, so
    /// imports, retries and the backfill after the studio question share one limit. The caller lands the outcome.
    func draw(_ job: Job) async -> Outcome? {
        guard let renderer else { return nil }
        await slots.acquire()
        defer { slots.release() }
        guard mayStart(job) else { return nil }
        return await Self.draw(job, renderer: renderer, processor: processor)
    }

    private nonisolated static func draw(
        _ job: Job,
        renderer: any StudioRendering,
        processor: any PhotoProcessing
    ) async -> Outcome {
        // Crops saved before the pipeline looked for faces in them are looked at here, as every crop is before it's
        // sent: Claude's box can't steer around a person behind the piece.
        if job.isCrop, await !processor.isFaceFree(crop: job.request.sourceJPEG) {
            Logger.studio.notice("No studio photo: the crop may show a face, so it wasn't sent")
            return Outcome(id: job.id, fingerprint: job.fingerprint, cutout: nil, mayNotBeSent: true)
        }
        do {
            let drawn = try await renderer.render(job.request).accepted()
            let cutout = try await processor.studioCutout(
                from: drawn,
                against: job.reference,
                background: job.request.background
            )
            return Outcome(id: job.id, fingerprint: job.fingerprint, cutout: cutout)
        } catch {
            Logger.studio.notice("No studio photo: \(reason(for: error), privacy: .public)")
            return Outcome(id: job.id, fingerprint: job.fingerprint, cutout: nil, failure: failure(for: error))
        }
    }

    /// Puts a drawing on its draft, or on the closet piece the draft became, if it's still for that photo.
    func land(_ outcome: Outcome) {
        let holder: any StudioPhotoHolding
        switch lookUp(outcome.id) {
        case let .found(found) where isCurrent(found, for: outcome.fingerprint):
            holder = found
        case .failed:
            // Not known to be gone: left pending, and unfinished, for the next launch to settle as failed.
            return
        case .found, .gone:
            unfinished.remove(Self.key(id: outcome.id, fingerprint: outcome.fingerprint))
            Logger.studio.info("A studio photo came back for a photo that changed or is gone; dropped")
            return
        }
        unfinished.remove(Self.key(id: outcome.id, fingerprint: outcome.fingerprint))
        if outcome.mayNotBeSent {
            holder.dropStudioSource()
        } else if let cutout = outcome.cutout {
            holder.acceptStudio(cutout)
        } else {
            holder.failStudio(outcome.failure)
        }
        save()
    }

    /// A drawing still pending when the app starts was lost with the last run: it can be tried again.
    func failInterrupted() {
        let drafts: [any StudioPhotoHolding] = (try? context.fetch(FetchDescriptor<CaptureDraft>())) ?? []
        let records: [any StudioPhotoHolding] = (try? context.fetch(FetchDescriptor<ItemRecord>())) ?? []
        // Filtered in Swift: a #Predicate on the Codable `studioState` enum silently matches nothing in SwiftData.
        let interrupted = (drafts + records).filter { $0.studioState == .pending }
        guard !interrupted.isEmpty else { return }
        interrupted.forEach { $0.failStudio(.interrupted) }
        save()
    }

    private func isCurrent(_ holder: some StudioPhotoHolding, for fingerprint: String) -> Bool {
        holder.studioState == .pending && holder.studioSource.map(CaptureModel.fingerprint(of:)) == fingerprint
    }

    private static func key(id: String, fingerprint: String) -> String {
        "\(id) \(fingerprint)"
    }

    private enum Lookup {
        case found(any StudioPhotoHolding)
        /// Neither a draft nor a closet piece has the id: discarded or deleted.
        case gone
        /// The store couldn't be read: whether the piece is there isn't known.
        case failed
    }

    private func lookUp(_ id: String) -> Lookup {
        do {
            return try find(id).map(Lookup.found) ?? .gone
        } catch {
            Logger.studio.error("Couldn't look up a piece for its studio photo: \(String(describing: error))")
            return .failed
        }
    }

    private static func holder(id: String, in context: ModelContext) throws -> (any StudioPhotoHolding)? {
        if let draft = try context.fetch(FetchDescriptor<CaptureDraft>(predicate: #Predicate { $0.draftID == id }))
            .first {
            return draft
        }
        return try context.fetch(FetchDescriptor<ItemRecord>(predicate: #Predicate { $0.itemID == id })).first
    }

    /// Why there's no studio photo, for the log: the kind of failure, never the photo or what the proxy said of it.
    nonisolated static func reason(for error: Error) -> String {
        switch error {
        case let error as StudioPhotoError:
            switch error {
            case .consentNeeded: "studio photos aren't allowed"
            case .noImage: "the reply had no image"
            case .noPiece: "nothing to cut out of the drawing"
            case let .judgedDifferent(problems):
                "the judge said it's a different piece: \(problems.joined(separator: ", "))"
            case .judgeUnavailable: "the judge gave no verdict"
            case .notWanted: "its photo changed or is gone before it was sent"
            case .backgroundChanged: "it was drawn on another background than the one asked for"
            }
        case let ClaudeError.api(status, type, _):
            "the proxy answered \(status) \(type ?? "")"
        case let error as URLError:
            "couldn't reach the proxy (\(error.code.rawValue))"
        case let error as DCError:
            "App Attest failed (\(error.errorCode))"
        default:
            "\(type(of: error))"
        }
    }

    /// Why there's no studio photo, for the note under the piece. Nil when the app knows too little to say more: an
    /// install App Attest couldn't verify, a request the proxy refused, an error it didn't expect. Not wanted and no
    /// permission get nil too: neither was a drawing that failed.
    nonisolated static func failure(for error: Error) -> StudioFailure? {
        switch error {
        case let StudioPhotoError.judgedDifferent(problems):
            // The judge's code for a photo that doesn't show enough of the piece: no difference was found.
            problems.contains { $0 != "insufficient_evidence" } ? .mismatch : .unsure
        case StudioPhotoError.backgroundChanged, StudioPhotoError.noPiece, StudioPhotoError.noImage,
             is ImagePipelineError:
            .unusable
        case StudioPhotoError.judgeUnavailable, is URLError:
            .unavailable
        case ClaudeError.api(_, "daily_cap"?, _): .limitToday
        case ClaudeError.api(_, "allowance_exceeded"?, _): .limitMonth
        case ClaudeError.api(_, "ai_paused"?, _): .paused
        case let error as ClaudeError where error.isRetryable: .unavailable
        default: nil
        }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Logger.studio.error("Couldn't save a studio photo: \(String(describing: error))")
        }
    }
}

/// A counting semaphore: `count` holders at a time, the rest wait their turn in order.
final class StudioSlots: Sendable {
    private struct State {
        var free: Int
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(count: Int) {
        state = OSAllocatedUnfairLock(initialState: State(free: count))
    }

    func acquire() async {
        await withCheckedContinuation { continuation in
            let isFree = state.withLock { state -> Bool in
                guard state.free > 0 else {
                    state.waiting.append(continuation)
                    return false
                }
                state.free -= 1
                return true
            }
            if isFree {
                continuation.resume()
            }
        }
    }

    func release() {
        let next = state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard !state.waiting.isEmpty else {
                state.free += 1
                return nil
            }
            return state.waiting.removeFirst()
        }
        next?.resume()
    }
}
