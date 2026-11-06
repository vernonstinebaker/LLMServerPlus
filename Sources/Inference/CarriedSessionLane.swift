import Foundation

public actor CarriedSessionLane {
    private let maxActive: Int
    private var heldKeys: Set<String> = []

    public init(maxActive: Int) {
        self.maxActive = max(1, maxActive)
    }

    public func acquire(key: String) -> Bool {
        if heldKeys.contains(key) {
            return true
        }
        guard heldKeys.count < maxActive else {
            return false
        }
        heldKeys.insert(key)
        return true
    }

    public func release(key: String) {
        heldKeys.remove(key)
    }
}
