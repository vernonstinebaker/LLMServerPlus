import Foundation

actor LockedData {
    private var value: Data?

    func set(_ value: Data?) {
        self.value = value
    }

    func get() -> Data? {
        value
    }
}
