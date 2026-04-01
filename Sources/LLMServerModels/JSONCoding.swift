import Foundation

public enum JSONCoding {
    private static let decoderKey = "com.llmserverplus.jsondecoder"
    private static let encoderKey = "com.llmserverplus.jsonencoder"
    
    private static var threadLocalDecoder: JSONDecoder {
        let threadDict = Thread.current.threadDictionary
        if let decoder = threadDict[decoderKey] as? JSONDecoder {
            return decoder
        }
        let newDecoder = JSONDecoder()
        threadDict[decoderKey] = newDecoder
        return newDecoder
    }
    
    private static var threadLocalEncoder: JSONEncoder {
        let threadDict = Thread.current.threadDictionary
        if let encoder = threadDict[encoderKey] as? JSONEncoder {
            return encoder
        }
        let newEncoder = JSONEncoder()
        newEncoder.outputFormatting = [.withoutEscapingSlashes]
        threadDict[encoderKey] = newEncoder
        return newEncoder
    }
    
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try threadLocalDecoder.decode(type, from: data)
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try threadLocalEncoder.encode(value)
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
