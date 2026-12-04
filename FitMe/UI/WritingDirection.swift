import Foundation
import os
import SwiftUI

/// Which way a block of text runs, for which side it sits on: the direction most of its strong characters take
/// (Unicode Bidi_Class L against R and AL), so an English sentence with a Hebrew piece name in it stays on the left
/// and a Hebrew one that starts with a brand goes right. A tie goes by the first strong character; no strong
/// character at all is left to right. The whole string is one block: paragraphs and isolates aren't looked at
/// separately. CoreText still orders the characters inside each line itself.
enum WritingDirection: Equatable {
    case leftToRight
    case rightToLeft

    /// By bidi class, not script: a letter isn't always strong (Arabic-Indic digits aren't), and a mark can be
    /// (the right-to-left mark is R).
    private static let leftToRightCharacter = pattern(#"\p{Bidi_Class=L}"#)
    private static let rightToLeftCharacter = pattern(#"[\p{Bidi_Class=R}\p{Bidi_Class=AL}]"#)
    private static let strongCharacter = pattern(#"[\p{Bidi_Class=L}\p{Bidi_Class=R}\p{Bidi_Class=AL}]"#)

    private static func pattern(_ pattern: String) -> NSRegularExpression? {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            Logger.chat.error("A writing direction pattern didn't compile: \(String(describing: error))")
            return nil
        }
    }

    init(of text: String) {
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        let leftToRight = Self.leftToRightCharacter?.numberOfMatches(in: text, range: range) ?? 0
        let rightToLeft = Self.rightToLeftCharacter?.numberOfMatches(in: text, range: range) ?? 0
        if rightToLeft != leftToRight {
            self = rightToLeft > leftToRight ? .rightToLeft : .leftToRight
            return
        }
        // A tie, or no strong character: the first strong one decides, and none means left to right.
        guard let first = Self.strongCharacter?.firstMatch(in: text, range: range) else {
            self = .leftToRight
            return
        }
        let firstIsRightToLeft = Self.rightToLeftCharacter?.firstMatch(in: text, range: first.range) != nil
        self = firstIsRightToLeft ? .rightToLeft : .leftToRight
    }

    var layoutDirection: LayoutDirection {
        switch self {
        case .leftToRight: .leftToRight
        case .rightToLeft: .rightToLeft
        }
    }
}

extension View {
    /// Lays this one view out in the direction `text` is written in: a Hebrew line aligned on the right, with
    /// anything beside it (a label's icon) on its right. The rest of the screen keeps its direction.
    func layoutDirection(following text: String) -> some View {
        environment(\.layoutDirection, WritingDirection(of: text).layoutDirection)
    }
}
