/// The neckline of a top, layer, jacket or dress, as tagging reads it. It goes with the piece's studio photo, as one
/// of the proxy's own words, so the redraw keeps the neckline instead of drawing another style (a wide neck drawn as a
/// mock neck). `none` is for anything that has no neckline; `unknown` when it can't be seen or wasn't asked.
enum Neckline: String, Codable, CaseIterable, Sendable {
    case crew
    case scoop
    case boat
    case vee
    case square
    case mock
    case turtleneck
    case shirtCollar
    case lapel
    case hood
    case cowl
    case offShoulder
    case halter
    case strapless
    case none
    case unknown
}
