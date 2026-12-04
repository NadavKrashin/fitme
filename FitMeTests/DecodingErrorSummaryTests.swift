import Foundation
import Testing
@testable import FitMe

/// A small answer shape: a list of outfits, each with an occasion from a closed set.
private struct Answer: Decodable {
    enum Kind: String, Decodable { case casual, work }

    struct Outfit: Decodable {
        let occasion: Kind
    }

    let reply: String
    let outfits: [Outfit]
}

/// What a log may say about JSON that didn't decode: where, never what.
struct DecodingErrorSummaryTests {
    private func summary(of json: String) throws -> String {
        do {
            _ = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        } catch let error as DecodingError {
            return error.summary
        }
        Issue.record("\(json) decoded")
        return ""
    }

    /// An occasion that isn't one of ours puts the model's words in the error's own description: they stay out.
    @Test func aValueThatIsntOursIsNotRepeated() throws {
        let summary = try summary(of: #"{"reply":"Hi","outfits":[{"occasion":"work"},{"occasion":"zanzibar"}]}"#)
        #expect(summary == "dataCorrupted at outfits[1].occasion")
        #expect(!summary.contains("zanzibar"))
    }

    @Test func aMissingKeyIsNamed() throws {
        #expect(try summary(of: #"{"outfits":[]}"#) == "keyNotFound reply at the top")
        #expect(try summary(of: #"{"reply":"Hi","outfits":[{}]}"#) == "keyNotFound occasion at outfits[0]")
    }

    @Test func textThatIsntJSONSaysOnlyThat() throws {
        let summary = try summary(of: #"{"reply": "zanzibar"#)
        #expect(summary == "dataCorrupted at the top")
    }

    @Test func aWrongTypeIsNamed() throws {
        #expect(try summary(of: #"{"reply":7,"outfits":[]}"#) == "typeMismatch at reply")
    }
}
