import DeviceCheck
import Foundation
import Testing
@testable import FitMe

/// What a failed inbox row says when tagging fails somewhere other than Claude.
struct CaptureErrorMessageTests {
    @Test(arguments: [
        (URLError(.notConnectedToInternet) as Error, CaptureModel.offlineMessage),
        (URLError(.timedOut) as Error, CaptureModel.offlineMessage),
        (
            DCError(.serverUnavailable) as Error,
            "Apple couldn't verify this iPhone just now (code 4). Try again in a minute."
        ),
        (DCError(.invalidKey) as Error, "Apple couldn't verify this iPhone just now (code 3). Try again in a minute."),
        // Anything else names itself, so a failure on a tester's phone can be traced.
        (
            NSError(domain: "NSOSStatusErrorDomain", code: -25299) as Error,
            "Tagging failed (NSOSStatusErrorDomain -25299). Try again or tag it by hand."
        ),
    ])
    func failuresOutsideClaudeSayWhatWentWrong(error: Error, message: String) {
        #expect(CaptureModel.message(for: error) == message)
    }

    @Test func claudeErrorsKeepTheirOwnMessages() {
        #expect(CaptureModel.message(for: ClaudeError.missingAPIKey) == ClaudeError.missingAPIKey.userMessage)
    }
}
