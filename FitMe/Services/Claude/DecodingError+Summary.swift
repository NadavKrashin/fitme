import Foundation

extension DecodingError {
    /// What went wrong and where, safe to log: the kind of error and the path through our own keys and array
    /// indices ("dataCorrupted at outfits[0].occasion"). Never `debugDescription` or the underlying error: an
    /// occasion that isn't one of ours puts the model's own words there.
    var summary: String {
        switch self {
        case let .typeMismatch(_, context):
            "typeMismatch at \(Self.path(context.codingPath))"
        case let .valueNotFound(_, context):
            "valueNotFound at \(Self.path(context.codingPath))"
        case let .keyNotFound(key, context):
            "keyNotFound \(key.stringValue) at \(Self.path(context.codingPath))"
        case let .dataCorrupted(context):
            "dataCorrupted at \(Self.path(context.codingPath))"
        @unknown default:
            "unknown decoding error"
        }
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        guard !keys.isEmpty else { return "the top" }
        return keys.reduce("") { path, key in
            if let index = key.intValue {
                return path + "[\(index)]"
            }
            return path.isEmpty ? key.stringValue : path + "." + key.stringValue
        }
    }
}
