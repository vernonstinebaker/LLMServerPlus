import Foundation
import IkigaJSON

public enum JSONCoding {
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try IkigaJSONDecoder().decode(type, from: data)
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try IkigaJSONEncoder().encode(value)
    }

    public static func encodeString<T: Encodable>(_ value: T) throws -> String {
        let data = try encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw JSONCodingError.invalidUTF8
        }
        return string
    }
}

public enum JSONCodingError: Error, Sendable {
    case invalidUTF8
}
