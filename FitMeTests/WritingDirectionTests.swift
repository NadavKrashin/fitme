import Testing
@testable import FitMe

/// Which side a block of text sits on: the direction most of its strong characters take.
struct WritingDirectionTests {
    @Test(arguments: [
        ("מה ללבוש לארוחת ערב?", WritingDirection.rightToLeft),
        ("ماذا ألبس الليلة؟", .rightToLeft),
        ("What should I wear tonight?", .leftToRight),
        // A Hebrew piece name in an English sentence: the sentence stays on the left.
        ("ז'קט ירוק pairs well with dark jeans", .leftToRight),
        // A brand at the start of a Hebrew sentence: the sentence goes right.
        ("Levi's 501 עם חולצה לבנה וסניקרס", .rightToLeft),
        ("20:00 — 🍷 «ארוחת ערב עם חברים»", .rightToLeft),
        ("٢٠ dinner tonight", .leftToRight),
        // Ties: three strong characters each way, decided by the first.
        ("abc אבג", .leftToRight),
        ("אבג abc", .rightToLeft),
        ("123 ?! 🙂", .leftToRight),
        ("", .leftToRight),
        ("מה ללבוש לארוחת ערב?\nמשהו לא רשמי מדי.\nותודה!", .rightToLeft),
    ])
    func followsTheDominantDirection(text: String, direction: WritingDirection) {
        #expect(WritingDirection(of: text) == direction, "\(text)")
    }
}
