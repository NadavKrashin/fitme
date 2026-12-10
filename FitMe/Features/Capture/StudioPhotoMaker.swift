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
    private let activity: any AppActivity
    private let context: ModelContext
    /// Saves the mark on a drawing sent again at launch, right before it's sent; tests pass one that fails.
    private let saveBeforeResending: (ModelContext) throws -> Void
    /// Jobs asked for and not landed yet, as `key(id:fingerprint:)`: queued or being drawn.
    private var unfinished: Set<String> = []
    /// One limit for every drawing, whoever asked for it.
    private let slots = StudioSlots(count: concurrency)
    /// The draft or closet piece with an id: nil when there's none, throwing when it couldn't be looked up.
    private let find: (String) throws -> (any StudioPhotoHolding)?

    /// - Parameters:
    ///   - renderer: Nil when this build has no way to make studio photos.
    ///   - saveBeforeResending: How the mark on a drawing sent again at launch is saved.
    ///   - lookUp: Finds a draft or closet piece by id; by default in `context`. Tests pass one that fails.
    init(
        renderer: (any StudioRendering)?,
        consent: any AIConsentStoring,
        processor: any PhotoProcessing,
        activity: any AppActivity,
        context: ModelContext,
        saveBeforeResending: @escaping (ModelContext) throws -> Void = { try $0.save() },
        lookUp: ((String) throws -> (any StudioPhotoHolding)?)? = nil
    ) {
        self.renderer = renderer
        self.consent = consent
        self.processor = processor
        self.activity = activity
        self.context = context
        self.saveBeforeResending = saveBeforeResending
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
        /// A drawing the last run lost, sent again: marked as such right before it's sent.
        var isResend = false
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
        /// Called off before it was sent: not a failed drawing.
        var wasCancelled = false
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
        holder.studioResent = nil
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
        await withTaskGroup(of: Void.self) { group in
            for job in jobs {
                group.addTask { await self.draw(job) }
            }
        }
    }

    /// One job's drawing, put where it belongs, once a shared slot is free and the app isn't in the background, if
    /// it's still wanted then (its photo may have been discarded or replaced while it waited). Every drawing goes
    /// through here, so imports, retries, launches and the backfill after the studio question share one limit.
    func draw(_ job: Job) async {
        guard let renderer else { return }
        await slots.acquire()
        defer { slots.release() }
        // Not started in the background: iOS may suspend the app mid-request, after the proxy has counted the photo.
        await activity.untilForeground()
        // The wait also ends when the job is called off (the launch's work cancelled). Nothing was sent, so it isn't
        // a failed drawing: the piece stays pending, and the next launch sends it.
        guard !Task.isCancelled else { return }
        // Held until the result is on the piece and saved, so leaving the app mid-drawing doesn't lose it.
        let hold = BackgroundHold(activity, name: "Studio photo")
        defer { hold.end() }
        guard mayStart(job), markResent(job) else { return }
        let outcome = await Self.draw(job, renderer: renderer, processor: processor)
        // Called off in the proxy's own wait before the send: as above.
        guard !outcome.wasCancelled else { return }
        land(outcome)
    }

    /// Marks a drawing sent again at launch and saves the mark, right before it goes: a launch that finds the mark on
    /// a piece still pending fails it instead of sending it a third time, so a crash while sending can't send again
    /// at every launch. Marked one at a time, not when the backlog is queued: one still queued when the app is closed
    /// again was never sent, and goes at the next launch. False when it mustn't be sent: the mark wasn't saved.
    private func markResent(_ job: Job) -> Bool {
        guard job.isResend else { return true }
        guard case let .found(holder) = lookUp(job.id) else { return false }
        holder.studioResent = true
        do {
            try saveBeforeResending(context)
            return true
        } catch {
            Logger.studio.error("Couldn't save the mark on a studio photo to send again: \(String(describing: error))")
            land(Outcome(id: job.id, fingerprint: job.fingerprint, cutout: nil, failure: .interrupted))
            return false
        }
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
        } catch is CancellationError {
            Logger.studio.info("A studio photo was called off before it was sent")
            return Outcome(id: job.id, fingerprint: job.fingerprint, cutout: nil, wasCancelled: true)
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

// MARK: - Drafts, closet pieces, and drawings the last run lost

extension StudioPhotoMaker {
    func job(for draft: CaptureDraft) -> Job? {
        job(
            for: draft,
            id: draft.draftID,
            category: draft.tags?.category,
            name: draft.tags?.name,
            colors: draft.proposedItem.colors
        )
    }

    func job(for record: ItemRecord) -> Job? {
        job(for: record, id: record.itemID, category: record.category, name: record.name, colors: record.item.colors)
    }

    /// The studio photos the last run lost (the app was closed while they were on their way), made again to be sent
    /// once more; each is marked when it's sent (`markResent`). A piece that isn't sent again fails, to be tried by
    /// hand: a draft still processing (it gets its own drawing when it's processed again), one already sent again,
    /// or one that can't be sent (nothing to draw from, no permission, a build without studio photos).
    func lostJobs(drafts: [CaptureDraft]) -> [Job] {
        let records = (try? context.fetch(FetchDescriptor<ItemRecord>())) ?? []
        // Filtered in Swift: a #Predicate on the Codable `studioState` enum silently matches nothing in SwiftData.
        let lostDrafts = drafts.filter { $0.studioState == .pending }
        let lostRecords = records.filter { $0.studioState == .pending }
        guard !lostDrafts.isEmpty || !lostRecords.isEmpty else { return [] }
        let jobs = lostDrafts.compactMap { resend($0, isAllowed: $0.status != .processing, job: job(for:)) }
            + lostRecords.compactMap { resend($0, isAllowed: true, job: job(for:)) }
        save()
        return jobs
    }

    /// One lost drawing's job again, as the second send, or nil with the piece failed.
    private func resend<Piece: StudioPhotoHolding>(
        _ piece: Piece,
        isAllowed: Bool,
        job makeJob: (Piece) -> Job?
    ) -> Job? {
        let mayResend = isAllowed && piece.studioResent != true
        // Failed first: a job is made only for a piece that isn't pending, and one that can't be made leaves it so.
        piece.failStudio(.interrupted)
        guard mayResend, var job = makeJob(piece) else { return nil }
        job.isResend = true
        return job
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
