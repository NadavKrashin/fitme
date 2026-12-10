extension AIConsentModel {
    /// Gives an answer, and sends the photos that waited for studio photos when it's what let them go: the
    /// explanation's Continue and the switches in Settings both can.
    func answer(sendingWaitingPhotosWith capture: CaptureModel, _ answer: (AIConsentModel) -> Void) {
        if turnsOnStudio(answering: answer) {
            Task { await capture.makeWaitingStudioPhotos() }
        }
    }
}
