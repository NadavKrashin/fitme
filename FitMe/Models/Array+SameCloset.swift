import FitEngine

extension [Item] {
    /// Whether two closets are the same, for screens that work a closet out once. `Item ==` is identity, so the
    /// pieces are compared field by field. Wear counts too: how recently a piece was worn moves outfits with it up or
    /// down, and so the looks counted. Order doesn't: two pieces with the same name can come back from the store
    /// either way round.
    func hasSameDetails(as other: [Item]) -> Bool {
        guard count == other.count else { return false }
        let byID = { (items: [Item]) in items.sorted { $0.id < $1.id } }
        return zip(byID(self), byID(other)).allSatisfy { $0.hasSameDetails(as: $1) }
    }
}
