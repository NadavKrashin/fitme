import FitEngine
import Foundation
import SwiftData
import Testing
@testable import FitMe

/// "Before you buy": a shop photo read in memory and judged against the closet.
@MainActor
struct StoreCheckModelTests: StoreCheckTesting {
    let container = try! Persistence.makeInMemoryContainer()
    let baselines = Counter()
    let considered = Counter()

    // MARK: Reading and judging

    @Test func aPhotoIsReadAndJudgedAgainstTheCloset() async throws {
        let check = model()

        await check.check(load(photo), closet: closet)

        let fit = try #require(judgedFit(check))
        #expect(fit.goesWith > 0)
        #expect(check.piece?.name == "Navy crewneck sweater")
        #expect(check.piece?.colors.first?.hex == "#1F2A44", "the colors are measured from the photo")
        #expect(check.photo?.processed.cutoutPNG == Data("cutout".utf8) + photo)
        #expect(check.photo?.fingerprint == CaptureModel.fingerprint(of: photo))
        #expect(try records().isEmpty && drafts().isEmpty, "nothing is stored before Bought it")
    }

    @Test func theCutoutIsCroppedToTheItemsBox() async {
        let check = model(tagger: FakeTagger(itemBox: ItemBox(x0: 100, y0: 100, x1: 900, y1: 900)))

        await check.check(load(photo), closet: closet)

        #expect(check.photo?.processed.cutoutPNG.starts(with: Data("cropped".utf8)) == true)
    }

    /// Preparing on the iPhone, then reading with Claude, then judging: each shows while it's under way.
    @Test func itGoesThroughEachStepInTurn() async {
        let loading = Gate(), tagger = HeldTagger(), judging = Gate()
        let check = model(tagger: tagger, consideringGate: judging)

        let photo = photo
        let run = Task {
            await check.check({
                await loading.pass()
                return photo
            }, closet: closet)
        }
        await loading.waitForArrivals(1)
        #expect(isStep(check, .preparing))
        loading.open()

        await tagger.waitForCall(1)
        #expect(isStep(check, .reading))
        tagger.release()

        await judging.waitForArrivals(1)
        #expect(isStep(check, .judging))
        judging.open()
        await run.value

        #expect(judgedFit(check) != nil)
    }

    private enum StepName {
        case preparing, reading, judging
    }

    private func isStep(_ model: StoreCheckModel, _ name: StepName) -> Bool {
        switch (model.step, name) {
        case (.preparing, .preparing), (.reading, .reading), (.judging, .judging): true
        default: false
        }
    }

    @Test func aPhotoThatCantBeReadOnTheIPhoneSaysSo() async {
        let check = model(processor: FakePhotoProcessor(fails: true))
        await check.check(load(photo), closet: closet)
        guard case .unreadablePhoto = check.step else {
            Issue.record("expected an unreadable photo, got \(check.step)")
            return
        }

        let notLoaded = model()
        await notLoaded.check({ throw ImagePipelineError.unreadableImage }, closet: closet)
        guard case .unreadablePhoto = notLoaded.step else {
            Issue.record("expected an unreadable photo, got \(notLoaded.step)")
            return
        }
    }

    // MARK: When Claude can't read it

    struct Failure: Sendable {
        let error: any Error
        let opensSettings: Bool
        let canRetry: Bool

        init(_ error: any Error, opensSettings: Bool = false, canRetry: Bool = false) {
            self.error = error
            self.opensSettings = opensSettings
            self.canRetry = canRetry
        }
    }

    nonisolated static let failures = [
        Failure(ClaudeError.consentNeeded, opensSettings: true),
        Failure(ClaudeError.missingAPIKey, opensSettings: true),
        Failure(ClaudeError.unavailable),
        Failure(ClaudeError.api(status: 429, type: "allowance_exceeded", message: nil)),
        Failure(ClaudeError.api(status: 503, type: "ai_paused", message: nil)),
        Failure(ClaudeError.api(status: 429, type: "daily_cap", message: nil)),
        Failure(ClaudeError.api(status: 529, type: "overloaded_error", message: nil), canRetry: true),
        Failure(ClaudeError.refusal(category: nil)),
        Failure(ClaudeError.invalidResponse, canRetry: true),
        Failure(URLError(.notConnectedToInternet), canRetry: true),
        Failure(TaggingError.invalidTags, canRetry: true),
        Failure(NSError(domain: "Test", code: 7), canRetry: true),
    ]

    @Test(arguments: failures.indices)
    func whenClaudeCantReadItItSaysWhyAndOffersToFillItIn(index: Int) async throws {
        let failure = Self.failures[index]
        let check = model(tagger: FakeTagger(error: failure.error))

        await check.check(load(photo), closet: closet)

        let shown = try #require(notRead(check))
        #expect(shown.opensSettings == failure.opensSettings)
        #expect(shown.canRetry == failure.canRetry)
        #expect(!shown.message.contains("by hand"), "\(shown.message)")
        #expect(check.photo != nil, "the photo is kept to fill in by hand")
        #expect(considered.total == 0)
    }

    @Test func messagesUseCapturesWordsWithThisScreensWayOut() {
        #expect(StoreCheckModel.message(for: ClaudeError.consentNeeded, access: .proxy)
            == "Claude is off. Turn it on in Settings, or fill in the details yourself.")
        #expect(StoreCheckModel.message(
            for: ClaudeError.api(status: 429, type: "allowance_exceeded", message: nil),
            access: .proxy
        )
            ==
            "You've used this month's AI allowance. It resets on the 1st; you can still fill in the details yourself.")
        #expect(StoreCheckModel.message(for: ClaudeError.missingAPIKey, access: .ownKey)
            == ClaudeError.missingAPIKey.userMessage)
        #expect(StoreCheckModel.message(for: TaggingError.invalidTags, access: .proxy)
            == CaptureModel.message(for: TaggingError.invalidTags))
    }

    /// Settings can fix a rejected request only with the owner's own key. Through FitMe's proxy a 401 is App Attest or
    /// the proxy's own key: no Settings button, and nothing about a key to fix.
    @Test(arguments: [ClaudeAccessKind.proxy, .ownKey])
    func aRejectedRequestOpensSettingsOnlyWithYourOwnKey(access: ClaudeAccessKind) {
        let rejected = StoreCheckModel.notRead(
            ClaudeError.api(status: 401, type: "authentication_error", message: nil),
            access: access
        )
        #expect(rejected.opensSettings == (access == .ownKey))
        #expect(rejected.message.contains("key") == (access == .ownKey), "\(rejected.message)")
        #expect(rejected.message.contains("Settings") == (access == .ownKey), "\(rejected.message)")
        for type in ["attestation_failed", "attestation_required"] {
            let unverified = StoreCheckModel.notRead(
                ClaudeError.api(status: 401, type: type, message: nil),
                access: access
            )
            #expect(!unverified.opensSettings)
            #expect(!unverified.message.contains("key"), "\(unverified.message)")
        }
        for error in [ClaudeError.consentNeeded, .missingAPIKey] {
            #expect(StoreCheckModel.notRead(error, access: access).opensSettings)
        }
    }

    @Test func detailsFilledInByHandAreJudgedLikeARead() async throws {
        let check = model(tagger: FakeTagger(error: ClaudeError.consentNeeded))
        await check.check(load(photo), closet: closet)

        check.fillIn()
        guard case .fillingIn = check.step else {
            Issue.record("expected filling in, got \(check.step)")
            return
        }
        var piece = try #require(check.blankPiece)
        #expect(piece.colors.first?.hex == "#1F2A44", "the photo's colors, measured on the iPhone")
        piece.category = .shoes
        piece.name = "Navy loafers"

        await check.judgeFilledIn(piece, closet: closet)

        #expect(judgedFit(check) != nil)
        #expect(check.piece?.category == .shoes)
    }

    /// Outfit titles are made from the piece's name: an unnamed one goes by its kind, and keeps no name of its own.
    @Test func anUnnamedPieceIsJudgedUnderItsKind() async throws {
        let check = model(tagger: FakeTagger(error: ClaudeError.consentNeeded))
        await check.check(load(photo), closet: closet)
        check.fillIn()
        var piece = try #require(check.blankPiece)
        piece.category = .top
        #expect(piece.name.isEmpty)

        await check.judgeFilledIn(piece, closet: closet)

        let fit = try #require(judgedFit(check))
        let shown = fit.examples.flatMap(\.outfit.items).filter { $0.id == piece.id }
        #expect(!shown.isEmpty)
        #expect(shown.allSatisfy { $0.name == "Top" })
        #expect(check.piece?.name == "", "Bought it still asks for a name")
    }

    @Test func tryingAgainAsksClaudeAboutTheSamePhoto() async {
        let tagger = HeldTagger(failures: [URLError(.timedOut)])
        tagger.release()
        let check = model(tagger: tagger)
        await check.check(load(photo), closet: closet)
        #expect(notRead(check)?.canRetry == true)

        await check.readAgain(closet: closet)

        #expect(tagger.calls == 2)
        #expect(judgedFit(check) != nil)
        #expect(check.photo?.fingerprint == CaptureModel.fingerprint(of: photo))
    }

    // MARK: Editing

    @Test func editedDetailsAreJudgedAgain() async throws {
        let check = model()
        await check.check(load(photo), closet: closet)
        var edited = try #require(check.piece)
        #expect(considered.total == 1)

        await check.edit(edited, closet: closet)
        #expect(considered.total == 1, "the same details aren't judged again")

        edited.category = .shoes
        edited.name = "Navy suede shoes"
        await check.edit(edited, closet: closet)

        #expect(considered.total == 2)
        #expect(check.piece?.category == .shoes)
        #expect(check.piece?.name == "Navy suede shoes")
        #expect(!check.isRejudging)
        #expect(judgedFit(check) != nil)
    }

    // MARK: Late results

    @Test func aReadingThatArrivesAfterClosingIsDropped() async {
        let tagger = HeldTagger()
        let check = model(tagger: tagger)
        let run = Task { await check.check(load(photo), closet: closet) }
        await tagger.waitForCall(1)

        check.cancel()
        tagger.release()
        await run.value

        #expect(check.piece == nil)
        #expect(considered.total == 0)
        #expect(tagger.cancelled == [true], "the request on its way is stopped")
    }

    @Test func aReadingThatArrivesAfterAnotherPhotoIsDropped() async {
        let tagger = HeldTagger()
        let check = model(tagger: tagger)
        let first = Task { await check.check(load(Data("first".utf8)), closet: closet) }
        await tagger.waitForCall(1)

        check.startOver()
        let second = Task { await check.check(load(Data("second".utf8)), closet: closet) }
        await tagger.waitForCall(2)
        tagger.release()
        await first.value
        await second.value

        #expect(check.photo?.fingerprint == CaptureModel.fingerprint(of: Data("second".utf8)))
        #expect(considered.total == 1)
        #expect(judgedFit(check) != nil)
    }

    @Test func aJudgmentOvertakenByAnotherEditIsDropped() async throws {
        let judging = Gate()
        let check = model(consideringGate: judging)
        judging.open(1)
        await check.check(load(photo), closet: closet)
        var unstyled = try #require(check.piece)
        unstyled.category = .accessory
        unstyled.name = "Sunglasses"
        var shoes = unstyled
        shoes.category = .shoes
        shoes.name = "Navy suede shoes"

        let firstEdit = Task { await check.edit(unstyled, closet: closet) }
        await judging.waitForArrivals(2)
        #expect(check.isRejudging, "the last result stays up while it's judged again")
        let secondEdit = Task { await check.edit(shoes, closet: closet) }
        await judging.waitForArrivals(3)

        // The newer judgment lands first; the older one arrives after it, and must not replace it.
        judging.releaseLatest()
        await secondEdit.value
        #expect(judgedFit(check) != nil)
        #expect(!check.isRejudging)
        judging.open()
        await firstEdit.value

        #expect(check.piece?.name == "Navy suede shoes")
        #expect(judgedFit(check) != nil, "the sunglasses' 'not styled' answer came late and was dropped")
        #expect(!check.isRejudging)
    }
}
