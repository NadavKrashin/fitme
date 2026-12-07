import Foundation

/// What the runner was asked to do, from its command line.
struct RunnerOptions {
    /// The stages a replay runs again; the rest are taken from the earlier run as they were.
    enum Stage: String, CaseIterable {
        /// `ImagePipeline.process`, then the crop to the saved tagging answer, then the studio request.
        case phone
        /// `ImagePipeline.studioCutout` on the saved drawing.
        case studio
    }

    enum Mode {
        /// Every photo in the folder through the whole chain, tagging and drawing through the staging proxy. With
        /// `tagOnly`, it stops after tagging and the studio request: nothing is drawn.
        case live(photos: URL, tagOnly: Bool)
        /// The local stages again on an earlier run's saved tagging answers and drawings. Nothing is sent, unless
        /// `rejudges`: then each saved drawing and the upload it was drawn from go to the staging proxy's judge again
        /// (judge calls only, nothing is drawn).
        case replay(earlier: URL, stages: Set<Stage>, rejudges: Bool)
        /// Each earlier run's saved upload drawn again through the staging proxy (and judged), with the request's
        /// fields as saved, or changed by a JSON file of overrides (`fields`): a prompt can be compared on the same
        /// upload.
        case redraw(earlier: URL, fields: URL?)
    }

    let mode: Mode
    let out: URL
    /// Only these photos (file names), when given: to run one again without paying for the rest.
    let only: Set<String>?

    static let usage = """
    usage: IngestionRunner --photos <folder> --out <folder> --live [--tag-only] [--only a.jpg,b.jpg]
           IngestionRunner --replay <earlier out> --out <folder> [--stages phone,studio] [--rejudge]
                           [--only a.jpg,b.jpg]
           IngestionRunner --replay <earlier out> --out <folder> --redraw [--fields <overrides.json>]
                           [--only a.jpg,b.jpg]

      --live     tags and redraws each photo through the staging proxy (costs a tag and a redraw per photo)
      --replay   runs the local stages again on an earlier run's saved tags and drawings; sends nothing, and
                 uses each drawing's saved verdict
      --rejudge  with --replay: asks the staging proxy's judge again about each saved drawing and the upload it
                 was drawn from (a judge call per photo, nothing drawn). Only a drawing whose recorded digests (its
                 own and its upload's) still match is sent; any other is marked drawingUnpaired, with the reason
      --tag-only with --live: tags each photo and prepares its studio request, and draws nothing
      --redraw   with --replay: draws each saved upload again through the staging proxy (a redraw and a judge
                 call per photo), with the request fields its phone pass prepared; an upload whose digest isn't
                 the one recorded is not sent (uploadUnverified)
      --fields   with --redraw: a JSON object of request fields to send instead of the recorded ones (name,
                 neckline, category, background), each checked against what the app sends; null leaves one out,
                 except the background, which can be changed but not left out
      --stages   which stages a replay runs again (default both): phone (process, crop, request), studio
                 (cutting out and checking the saved drawing)
    The output folder must be outside the FitMe checkout and any other git checkout, and apart from the photos; the
    runner writes only into folders it made.
    """

    static func parse(_ arguments: [String]) throws -> RunnerOptions {
        let (values, flags) = try read(arguments)
        let (isLive, rejudges) = (flags.contains("--live"), flags.contains("--rejudge"))
        let (tagOnly, redraws) = (flags.contains("--tag-only"), flags.contains("--redraw"))
        guard !tagOnly || isLive, !redraws || values["--replay"] != nil else {
            throw RunnerError.usage("--tag-only is for --live, --redraw for --replay")
        }
        guard values["--fields"] == nil || redraws else { throw RunnerError.usage("--fields is for --redraw") }
        guard let out = values["--out"] else { throw RunnerError.usage("--out is required") }
        let only = values["--only"].map { Set($0.split(separator: ",").map(String.init)) }
        let mode: Mode
        switch (isLive, values["--photos"], values["--replay"]) {
        case let (true, photos?, nil):
            guard values["--stages"] == nil, !rejudges else {
                throw RunnerError.usage("--stages and --rejudge are for --replay")
            }
            mode = .live(photos: URL(fileURLWithPath: photos), tagOnly: tagOnly)
        case let (false, nil, earlier?) where redraws:
            guard values["--stages"] == nil, !rejudges else {
                throw RunnerError.usage("--redraw draws and judges anew: it takes no --stages or --rejudge")
            }
            mode = .redraw(
                earlier: URL(fileURLWithPath: earlier),
                fields: values["--fields"].map(URL.init(fileURLWithPath:))
            )
        case let (false, nil, earlier?):
            let stages = try stages(values["--stages"])
            guard !rejudges || stages.contains(.studio) else {
                throw RunnerError.usage("--rejudge needs the studio stage: the verdict decides only what it does")
            }
            mode = .replay(earlier: URL(fileURLWithPath: earlier), stages: stages, rejudges: rejudges)
        case (false, _?, nil):
            throw RunnerError.usage("sending photos to the proxy needs --live")
        default:
            throw RunnerError.usage("give either --photos with --live, or --replay")
        }
        return RunnerOptions(mode: mode, out: URL(fileURLWithPath: out), only: only)
    }

    /// The options with values, and the flags.
    private static func read(_ arguments: [String]) throws -> (values: [String: String], flags: Set<String>) {
        var values: [String: String] = [:]
        var flags: Set<String> = []
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--live", "--rejudge", "--tag-only", "--redraw":
                flags.insert(argument)
            case "--photos", "--out", "--replay", "--stages", "--only", "--fields":
                guard let value = rest.popFirst() else { throw RunnerError.usage("\(argument) needs a value") }
                values[argument] = value
            default:
                throw RunnerError.usage("unknown argument \(argument)")
            }
        }
        return (values, flags)
    }

    private static func stages(_ text: String?) throws -> Set<Stage> {
        guard let text else { return Set(Stage.allCases) }
        return try Set(text.split(separator: ",").map { name in
            guard let stage = Stage(rawValue: String(name)) else { throw RunnerError.usage("unknown stage \(name)") }
            return stage
        })
    }
}

enum RunnerError: Error, CustomStringConvertible {
    case usage(String)
    case outInsideCheckout(String)
    case outInsideGitCheckout(String, repository: String)
    case missing(String)
    case notRunnerFolder(String)
    /// A drawing whose pair (it and the upload it was drawn from) can't be confirmed: never judged again, nor accepted.
    case unpairedDrawing(String)
    /// A saved upload that may be a raw crop showing a face: never sent again.
    case uploadMayShowFace

    var description: String {
        switch self {
        case let .usage(problem): "\(problem)\n\n\(RunnerOptions.usage)"
        case let .outInsideCheckout(path): "refusing to write inside the FitMe checkout: \(path)"
        case let .outInsideGitCheckout(path, repository):
            "refusing to write inside a git checkout (\(repository)), where private photos could be committed: \(path)"
        case let .missing(what): "missing \(what)"
        case let .unpairedDrawing(reason): "the drawing's pair can't be confirmed: \(reason)"
        case .uploadMayShowFace: PhotoRun.mayShowFace
        case let .notRunnerFolder(path):
            "refusing to empty or write into a folder the runner didn't make (no \(OutputFolder.marker)): \(path)"
        }
    }
}
