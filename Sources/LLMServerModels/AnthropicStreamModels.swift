import Foundation

public extension AnthropicModels {
    struct MessageStartEvent: Codable, Sendable {
        public let type: String
        public let message: MessagesResponse

        public init(type: String, message: MessagesResponse) {
            self.type = type
            self.message = message
        }
    }

    struct ContentBlockStartEvent: Codable, Sendable {
        public let type: String
        public let index: Int
        public let contentBlock: ContentBlock

        private enum CodingKeys: String, CodingKey {
            case type, index
            case contentBlock = "content_block"
        }

        public init(type: String, index: Int, contentBlock: ContentBlock) {
            self.type = type
            self.index = index
            self.contentBlock = contentBlock
        }
    }

    struct ContentBlockDelta: Codable, Sendable {
        public let type: String
        public let text: String?
        public let partialJson: String?

        private enum CodingKeys: String, CodingKey {
            case type, text
            case partialJson = "partial_json"
        }

        public init(type: String, text: String? = nil, partialJson: String? = nil) {
            self.type = type
            self.text = text
            self.partialJson = partialJson
        }
    }

    struct ContentBlockDeltaEvent: Codable, Sendable {
        public typealias Delta = AnthropicModels.ContentBlockDelta

        public let type: String
        public let index: Int
        public let delta: Delta

        public init(type: String, index: Int, delta: Delta) {
            self.type = type
            self.index = index
            self.delta = delta
        }
    }

    struct ContentBlockStopEvent: Codable, Sendable {
        public let type: String
        public let index: Int

        public init(type: String, index: Int) {
            self.type = type
            self.index = index
        }
    }

    struct MessageDelta: Codable, Sendable {
        public let stopReason: String?
        public let stopSequence: String?

        private enum CodingKeys: String, CodingKey {
            case stopReason = "stop_reason"
            case stopSequence = "stop_sequence"
        }

        public init(stopReason: String? = nil, stopSequence: String? = nil) {
            self.stopReason = stopReason
            self.stopSequence = stopSequence
        }
    }

    struct MessageDeltaEvent: Codable, Sendable {
        public typealias Delta = AnthropicModels.MessageDelta

        public let type: String
        public let delta: Delta
        public let usage: Usage?

        public init(type: String, delta: Delta, usage: Usage? = nil) {
            self.type = type
            self.delta = delta
            self.usage = usage
        }
    }

    enum StreamEvent {
        public typealias MessageStartEvent = AnthropicModels.MessageStartEvent
        public typealias ContentBlockStartEvent = AnthropicModels.ContentBlockStartEvent
        public typealias ContentBlockDeltaEvent = AnthropicModels.ContentBlockDeltaEvent
        public typealias ContentBlockStopEvent = AnthropicModels.ContentBlockStopEvent
        public typealias MessageDeltaEvent = AnthropicModels.MessageDeltaEvent
    }
}
