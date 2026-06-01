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

actor LockedStrings {
    private var values: [String] = []

    func append(_ value: String) {
        values.append(value)
    }

    func get() -> [String] {
        values
    }
}
