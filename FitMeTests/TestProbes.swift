import FitEngine
import Foundation
@testable import FitMe

// Small recorders for tests that need to know what a fake was asked.

final class Counter: @unchecked Sendable {
    // Unchecked: guarded by the lock.
    private let lock = NSLock()
    private var value = 0

    func add() {
        lock.withLock { value += 1 }
    }

    var total: Int {
        lock.withLock { value }
    }
}

/// What a search was asked to build around, for tests that pass their own search.
final class AnchorLog: @unchecked Sendable {
    // Unchecked: guarded by the lock.
    private let lock = NSLock()
    private var anchors: [Item?] = []

    func record(_ anchor: Item?) {
        lock.withLock { anchors.append(anchor) }
    }

    var last: Item? {
        lock.withLock { anchors.last.flatMap(\.self) }
    }
}

/// A value a test changes behind a fake's back.
final class Box<Value: Sendable>: @unchecked Sendable {
    // Unchecked: guarded by the lock.
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
