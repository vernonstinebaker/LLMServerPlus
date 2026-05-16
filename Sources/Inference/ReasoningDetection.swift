import Foundation

public enum ReasoningSegment: Equatable, Sendable {
    case content(String)
    case reasoning(String)

    var runtimeEvent: ModelRuntimeEvent? {
        switch self {
        case let .content(text):
            text.isEmpty ? nil : .tokens(text)
        case let .reasoning(text):
            .reasoning(text)
        }
    }
}

public struct ReasoningDetection: Sendable {
    private static let allowedTags: [String] = ["think", "thinking"]

    private enum State {
        case text
        case inTag(accumulated: String)
        case inReasoning(tag: String)
        case inCloseTag(tag: String, tagAccumulated: String)
    }

    private var state: State = .text
    private var contentBuffer = ""
    private var reasoningBuffer = ""
    private var hasStreamedReasoningForCurrentBlock = false

    public init() {}

    /// Start already inside a reasoning block (e.g. the chat template pre-injected `<think>`).
    public init(preInjectedTag tag: String) {
        state = .inReasoning(tag: tag)
    }

    public mutating func feed(_ input: String) -> [ReasoningSegment] {
        var result: [ReasoningSegment] = []
        for char in input {
            process(char: char, into: &result)
        }
        if case .text = state {
            result += drainContent()
        }
        if case .inReasoning = state {
            result += drainReasoning()
        }
        return result
    }

    public mutating func flush() -> [ReasoningSegment] {
        var result: [ReasoningSegment] = []
        switch state {
        case .text:
            break
        case let .inTag(accumulated):
            contentBuffer += accumulated
        case .inReasoning:
            result += drainContent()
            result += drainReasoning()
            hasStreamedReasoningForCurrentBlock = false
        case let .inCloseTag(_, tagAccumulated):
            result += drainContent()
            result += drainReasoning()
            hasStreamedReasoningForCurrentBlock = false
            contentBuffer += tagAccumulated
        }
        state = .text
        result += drainContent()
        return result
    }

    private mutating func process(char: Character, into result: inout [ReasoningSegment]) {
        switch state {
        case .text:
            if char == "<" {
                state = .inTag(accumulated: "<")
            } else {
                contentBuffer.append(char)
            }

        case let .inTag(accumulated):
            let next = accumulated + String(char)
            if char == ">" {
                // Only opening tags (not </tag>) trigger reasoning mode.
                let tagName = parsedOpenTagName(next)
                if let tag = tagName, Self.allowedTags.contains(tag) {
                    result += drainContent()
                    hasStreamedReasoningForCurrentBlock = false
                    state = .inReasoning(tag: tag)
                } else {
                    contentBuffer += next
                    state = .text
                }
            } else if char == "<" {
                contentBuffer += accumulated
                state = .inTag(accumulated: "<")
            } else if !couldBeTagPrefix(next) {
                contentBuffer += next
                state = .text
            } else {
                state = .inTag(accumulated: next)
            }

        case let .inReasoning(tag):
            if char == "<" {
                state = .inCloseTag(tag: tag, tagAccumulated: "<")
            } else {
                reasoningBuffer.append(char)
            }

        case let .inCloseTag(tag, tagAccumulated):
            processCloseTag(
                char: char,
                tag: tag,
                tagAccumulated: tagAccumulated,
                into: &result
            )
        }
    }

    private mutating func processCloseTag(
        char: Character,
        tag: String,
        tagAccumulated: String,
        into result: inout [ReasoningSegment]
    ) {
        let next = tagAccumulated + String(char)
        if char == ">" {
            let tagName = parsedTagName(next)
            if tagName == "/" + tag || tagName == tag {
                let resolvedName = parsedCloseTagName(next)
                if resolvedName == tag {
                    result += drainContent()
                    let drained = drainReasoning()
                    if drained.isEmpty, !hasStreamedReasoningForCurrentBlock {
                        result.append(.reasoning(""))
                    } else {
                        result += drained
                    }
                    hasStreamedReasoningForCurrentBlock = false
                    state = .text
                } else {
                    result += drainContent()
                    result += drainReasoning()
                    contentBuffer += next
                    state = .text
                }
            } else {
                result += drainContent()
                result += drainReasoning()
                contentBuffer += next
                state = .text
            }
        } else if char == "<" {
            reasoningBuffer += tagAccumulated
            state = .inCloseTag(tag: tag, tagAccumulated: "<")
        } else if !couldBeCloseTagPrefix(next, expectedTag: tag) {
            if couldBeAnyAllowedCloseTagPrefix(next) {
                state = .inCloseTag(tag: tag, tagAccumulated: next)
            } else {
                reasoningBuffer += next
                state = .inReasoning(tag: tag)
            }
        } else {
            state = .inCloseTag(tag: tag, tagAccumulated: next)
        }
    }

    private mutating func drainContent() -> [ReasoningSegment] {
        guard !contentBuffer.isEmpty else { return [] }
        let s = contentBuffer
        contentBuffer = ""
        return [.content(s)]
    }

    private mutating func drainReasoning() -> [ReasoningSegment] {
        guard !reasoningBuffer.isEmpty else { return [] }
        let s = reasoningBuffer
        reasoningBuffer = ""
        hasStreamedReasoningForCurrentBlock = true
        return [.reasoning(s)]
    }

    private func parsedTagName(_ tag: String) -> String? {
        guard tag.hasPrefix("<"), tag.hasSuffix(">") else { return nil }
        let inner = tag.dropFirst().dropLast()
        let name = inner.hasPrefix("/") ? String(inner.dropFirst()) : String(inner)
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        return name
    }

    /// Like `parsedTagName` but returns `nil` for closing tags (`</tag>`).
    private func parsedOpenTagName(_ tag: String) -> String? {
        guard tag.hasPrefix("<"), tag.hasSuffix(">") else { return nil }
        let inner = tag.dropFirst().dropLast()
        guard !inner.hasPrefix("/") else { return nil } // closing tag — not an opener
        guard !inner.isEmpty, inner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        return String(inner)
    }

    private func parsedCloseTagName(_ tag: String) -> String? {
        guard tag.hasPrefix("</"), tag.hasSuffix(">") else { return nil }
        let inner = tag.dropFirst(2).dropLast()
        guard !inner.isEmpty, inner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        return String(inner)
    }

    private func couldBeTagPrefix(_ s: String) -> Bool {
        guard s.hasPrefix("<") else { return false }
        let rest = s.dropFirst()
        if rest.isEmpty { return true }
        let name = rest.hasPrefix("/") ? rest.dropFirst() : rest
        if name.isEmpty { return true }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private func couldBeCloseTagPrefix(_ s: String, expectedTag: String) -> Bool {
        guard s.hasPrefix("<") else { return false }
        let rest = s.dropFirst()
        if rest.isEmpty { return true }
        guard rest.hasPrefix("/") else { return false }
        let name = rest.dropFirst()
        if name.isEmpty { return true }
        return expectedTag.hasPrefix(String(name))
    }

    private func couldBeAnyAllowedCloseTagPrefix(_ s: String) -> Bool {
        Self.allowedTags.contains { couldBeCloseTagPrefix(s, expectedTag: $0) }
    }
}
