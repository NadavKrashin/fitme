import FitEngine
import Foundation
import os
@testable import FitMe

struct FakePhotoProcessor: PhotoProcessing {
    var fails = false
    /// Whether the piece was found, so a studio photo can be drawn from it.
    var hasStudioSource = false
    /// The studio photo fails its check (a different piece came back).
    var rejectsStudio = false

    func process(_ imageData: Data) async throws -> ProcessedPhoto {
        if fails {
            throw ImagePipelineError.unreadableImage
        }
        return ProcessedPhoto(
            photoJPEG: Data("photo".utf8) + imageData,
            cutoutPNG: Data("cutout".utf8) + imageData,
            taggingJPEG: imageData,
            colors: [ItemColor(hex: "#1F2A44")],
            hasCutout: true,
            studioSource: hasStudioSource ? Data("source".utf8) + imageData : nil
        )
    }

    /// Marks the cutout so tests can tell the crop ran, and the turn it was given.
    func crop(_ photo: ProcessedPhoto, to _: ItemBox, turn: QuarterTurn) async throws -> ProcessedPhoto {
        let turned = turn == .upright ? Data() : Data("turned \(turn.rawValue)".utf8)
        return ProcessedPhoto(
            photoJPEG: photo.photoJPEG,
            cutoutPNG: turned + Data("cropped".utf8) + photo.cutoutPNG,
            taggingJPEG: photo.taggingJPEG,
            colors: photo.colors,
            hasCutout: photo.hasCutout,
            studioSource: photo.studioSource
        )
    }

    /// "studio" and the drawing: what a piece shows once its studio photo is accepted.
    func studioCutout(
        from image: Data,
        against _: StudioReference,
        background _: StudioBackground
    ) async throws -> Data {
        if rejectsStudio {
            throw StudioPhotoError.colorsChanged("a color of the piece is missing")
        }
        return Data("studio".utf8) + image
    }
}

/// Draws "drawn" + the source, records every request, and can hold drawings until a test lets them go, so a test
/// decides what happens while one is on its way.
final class FakeStudio: StudioRendering, Sendable {
    private struct State {
        var requests: [StudioRequest] = []
        var isHolding = false
        var waiting: [CheckedContinuation<Void, Never>] = []
        var error: ClaudeError?
        var drawing = 0
        var mostAtOnce = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(error: ClaudeError? = nil) {
        state.withLock { $0.error = error }
    }

    /// Drawings from now on fail with `error`, or succeed with nil.
    func fail(with error: ClaudeError?) {
        state.withLock { $0.error = error }
    }

    var requests: [StudioRequest] {
        state.withLock { $0.requests }
    }

    /// The most drawings that were ever on their way at once.
    var mostAtOnce: Int {
        state.withLock { $0.mostAtOnce }
    }

    /// Drawings asked for and not yet let go.
    var held: Int {
        state.withLock { $0.waiting.count }
    }

    func hold() {
        state.withLock { $0.isHolding = true }
    }

    func releaseAll() {
        let waiting = state.withLock { state in
            defer {
                state.waiting = []
                state.isHolding = false
            }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }

    func render(_ request: StudioRequest) async throws -> Data {
        await withCheckedContinuation { continuation in
            let passes = state.withLock { state -> Bool in
                state.requests.append(request)
                state.drawing += 1
                state.mostAtOnce = max(state.mostAtOnce, state.drawing)
                guard state.isHolding else { return true }
                state.waiting.append(continuation)
                return false
            }
            if passes {
                continuation.resume()
            }
        }
        let error = state.withLock { state -> ClaudeError? in
            state.drawing -= 1
            return state.error
        }
        if let error {
            throw error
        }
        return Data("drawn".utf8) + request.sourceJPEG
    }
}
