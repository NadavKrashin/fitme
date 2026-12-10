import DeviceCheck
import FitEngine
import Foundation
import os

// MARK: - What the proxy answered

extension StudioPhotoMaker {
    /// Asks for the job's drawing until it lands: again while the proxy is still making it, once more after a
    /// dropped connection, and once under a new attempt when the proxy says the attempt is gone.
    func ask(for first: Job, renderer: any StudioRendering) async {
        var job = first
        var inProgress = 0
        var isAskedAgain = false
        while true {
            switch await Self.draw(job, renderer: renderer, processor: processor) {
            case .cancelled:
                // Called off before or after the send: left pending with its attempt, for the next launch.
                return
            case .inProgress:
                inProgress += 1
                guard inProgress < Self.inProgressAnswers else {
                    return failWithoutAnswer(job)
                }
                do {
                    try await pause(Self.inProgressPause)
                } catch {
                    return
                }
            case .noAnswer:
                guard isAskedAgain else {
                    isAskedAgain = true
                    continue
                }
                return failWithoutAnswer(job)
            case .gone:
                guard let replacement = replace(job) else { return }
                job = replacement
            case let .answered(outcome):
                let landing = land(outcome)
                // Told only once the reply is dealt with and saved: a piece left pending picks it up for free.
                if outcome.replied, landing == .saved || landing == .dropped {
                    await renderer.received(attempt: outcome.attempt)
                }
                return
            }
        }
    }

    func failWithoutAnswer(_ job: Job) {
        var unanswered = Outcome(job)
        unanswered.failure = .unavailable
        unanswered.keepsAttempt = true
        land(unanswered)
    }

    /// The proxy will never draw this attempt (it was received, expired or lost), or it was asked for with other
    /// inputs. The one replacement, marked and saved before it's sent, or the piece fails if it was used. Nil when
    /// nothing more is sent.
    func replace(_ job: Job) -> Job? {
        let holder: any StudioPhotoHolding
        switch lookUp(job.id) {
        case let .found(found) where isCurrent(found, for: job.fingerprint, attempt: job.attempt.id):
            holder = found
        case .failed:
            return nil
        case .found, .gone:
            unfinished.remove(job.key)
            return nil
        }
        guard holder.studioResent != true, let next = self.job(for: holder, id: job.id, attempt: job.attempt.replaced())
        else {
            var interrupted = Outcome(job)
            interrupted.failure = .interrupted
            land(interrupted)
            return nil
        }
        // A second counted drawing, accepted once.
        unfinished.remove(job.key)
        holder.attempt = next.attempt
        holder.studioResent = true
        return savedBeforeSending(next) ? next : nil
    }

    /// One ask's answer, as far as what happens next goes.
    enum Answer: Sendable {
        /// A result to put on the piece: a studio photo, or why there's none.
        case answered(Outcome)
        /// The proxy is still making this attempt's drawing: ask again in a moment.
        case inProgress
        /// The proxy will never draw this attempt, or it was for other inputs.
        case gone
        /// No answer came: the connection failed or timed out.
        case noAnswer
        /// Called off, before or after the send.
        case cancelled
    }

    /// Sends one ask for the job's drawing, and cuts out what comes back.
    nonisolated static func draw(
        _ job: Job,
        renderer: any StudioRendering,
        processor: any PhotoProcessing
    ) async -> Answer {
        // Crops saved before the pipeline looked for faces in them are looked at here, as every crop is before it's
        // sent: Claude's box can't steer around a person behind the piece.
        if job.isCrop, await !processor.isFaceFree(crop: job.request.sourceJPEG) {
            Logger.studio.notice("No studio photo: the crop may show a face, so it wasn't sent")
            var withheld = Outcome(job)
            withheld.mayNotBeSent = true
            return .answered(withheld)
        }
        let drawing: StudioDrawing
        do {
            drawing = try await renderer.render(job.request)
        } catch {
            return answer(to: error, for: job)
        }
        // From here on the proxy has answered with a drawing, whatever becomes of it.
        var outcome = Outcome(job)
        outcome.replied = true
        do {
            let cutout = try await processor.studioCutout(
                from: drawing.accepted(),
                against: job.reference,
                background: job.request.background
            )
            outcome.cutout = cutout
            outcome.colors = await processor.colors(ofCutout: cutout)
        } catch {
            Logger.studio.notice("No studio photo: \(reason(for: error), privacy: .public)")
            outcome.failure = failure(for: error)
        }
        return .answered(outcome)
    }

    /// What a send that threw means. An unreadable 2xx reply (`.noImage`) is the proxy's answer too.
    private nonisolated static func answer(to error: Error, for job: Job) -> Answer {
        switch error {
        case is CancellationError:
            Logger.studio.info("A studio photo was called off")
            return .cancelled
        case let error as URLError where error.code == .cancelled:
            Logger.studio.info("A studio photo was called off")
            return .cancelled
        case is URLError:
            Logger.studio.notice("No answer for a studio photo: \(reason(for: error), privacy: .public)")
            return .noAnswer
        case let ClaudeError.api(status, nil, _) where (500 ..< 600).contains(status):
            // Not the proxy's (its errors all have a type): the gateway in front of it, whose page says nothing about
            // the drawing, which the proxy may have made.
            Logger.studio.notice("No answer for a studio photo: \(reason(for: error), privacy: .public)")
            return .noAnswer
        case ClaudeError.api(_, "studio_in_progress"?, _):
            return .inProgress
        case ClaudeError.api(_, "attempt_gone"?, _), ClaudeError.api(_, "attempt_mismatch"?, _):
            Logger.studio.notice("A studio photo's attempt can't be drawn: \(reason(for: error), privacy: .public)")
            return .gone
        default:
            Logger.studio.notice("No studio photo: \(reason(for: error), privacy: .public)")
            var outcome = Outcome(job)
            outcome.failure = failure(for: error)
            outcome.replied = error as? StudioPhotoError == .noImage
            return .answered(outcome)
        }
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
}
