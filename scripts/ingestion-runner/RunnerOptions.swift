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
        /// Every photo in the folder through the whole chain, tagging and drawing through the staging proxy.
        case live(photos: URL)
        /// The local stages again on an earlier run's saved tagging answers and drawings. Nothing is sent, unless
        /// `rejudges`: then each saved drawing and the upload it was drawn from go to the staging proxy's judge again
        /// (judge calls only, nothing is drawn).
        case replay(earlier: URL, stages: Set<Stage>, rejudges: Bool)
    }

    let mode: Mode
    let out: URL
    /// Only these photos (file names), when given: to run one again without paying for the rest.
    let only: Set<String>?

    static let usage = """
    usage: IngestionRunner --photos <folder> --out <folder> --live [--only a.jpg,b.jpg]
           IngestionRunner --replay <earlier out> --out <folder> [--stages phone,studio] [--rejudge]
                           [--only a.jpg,b.jpg]

      --live     tags and redraws each photo through the staging proxy (costs a tag and a redraw per photo)
      --replay   runs the local stages again on an earlier run's saved tags and drawings; sends nothing, and
                 uses each drawing's saved verdict
      --rejudge  with --replay: asks the staging proxy's judge again about each saved drawing and the upload it
                 was drawn from (a judge call per photo, nothing drawn)
      --stages   which stages a replay runs again (default both): phone (process, crop, request), studio
                 (cutting out and checking the saved drawing)
    The output folder must be outside the FitMe checkout and apart from the photos; the runner writes only into
    folders it made.
    """

    static func parse(_ arguments: [String]) throws -> RunnerOptions {
        let (values, flags) = try read(arguments)
        let (isLive, rejudges) = (flags.contains("--live"), flags.contains("--rejudge"))
        guard let out = values["--out"] else { throw RunnerError.usage("--out is required") }
        let only = values["--only"].map { Set($0.split(separator: ",").map(String.init)) }
        let mode: Mode
        switch (isLive, values["--photos"], values["--replay"]) {
        case let (true, photos?, nil):
            guard values["--stages"] == nil, !rejudges else {
                throw RunnerError.usage("--stages and --rejudge are for --replay")
            }
            mode = .live(photos: URL(fileURLWithPath: photos))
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
            case "--live", "--rejudge":
                flags.insert(argument)
            case "--photos", "--out", "--replay", "--stages", "--only":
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
    case missing(String)
    case notRunnerFolder(String)
    /// A drawing whose upload isn't known to be the one it was drawn from: never judged again.
    case unpairedDrawing

    var description: String {
        switch self {
        case let .usage(problem): "\(problem)\n\n\(RunnerOptions.usage)"
        case let .outInsideCheckout(path): "refusing to write inside the FitMe checkout: \(path)"
        case let .missing(what): "missing \(what)"
        case .unpairedDrawing: "the drawing's own upload isn't known"
        case let .notRunnerFolder(path):
            "refusing to empty or write into a folder the runner didn't make (no \(OutputFolder.marker)): \(path)"
        }
    }
}
