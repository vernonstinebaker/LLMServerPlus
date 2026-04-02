import Foundation
import LLMServerModels

public enum ReasoningSegment: Equatable, Sendable {
    case content(String)
    case reasoning(String)

    var runtimeEvent: ModelRuntimeEvent? {
        switch self {
        case .content(let text):
            return text.isEmpty ? nil : .tokens(text)
        case .reasoning(let text):
            return .reasoning(text)
        }
    }
}

public struct ReasoningDetection: Sendable {
    private static let allowedTags: [String] = ["think", "thinking"]

    private enum State: Sendable {
        case text
        case inTag(accumulated: String)
        case inReasoning(tag: String, accumulated: String)
        case inCloseTag(tag: String, reasoningAccumulated: String, tagAccumulated: String)
    }

    private var state: State = .text
    private var contentBuffer = ""

    public init() {}

    public mutating func feed(_ input: String) -> [ReasoningSegment] {
        var result: [ReasoningSegment] = []
        for char in input {
            process(char: char, into: &result)
        }
        if case .text = state {
            result += drainContent()
        }
        return result
    }

    public mutating func flush() -> [ReasoningSegment] {
        var result: [ReasoningSegment] = []
        switch state {
        case .text:
            break
        case .inTag(let accumulated):
            contentBuffer += accumulated
        case .inReasoning(_, let accumulated):
            result += drainContent()
            result.append(.reasoning(accumulated))
        case .inCloseTag(_, let reasoningAccumulated, let tagAccumulated):
            result += drainContent()
            result.append(.reasoning(reasoningAccumulated))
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

        case .inTag(let accumulated):
            let next = accumulated + String(char)
            if char == ">" {
                let tagName = parsedTagName(next)
                if let tag = tagName, Self.allowedTags.contains(tag) {
                    result += drainContent()
                    state = .inReasoning(tag: tag, accumulated: "")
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

        case .inReasoning(let tag, let accumulated):
            if char == "<" {
                state = .inCloseTag(tag: tag, reasoningAccumulated: accumulated, tagAccumulated: "<")
            } else {
                state = .inReasoning(tag: tag, accumulated: accumulated + String(char))
            }

        case .inCloseTag(let tag, let reasoningAccumulated, let tagAccumulated):
            let next = tagAccumulated + String(char)
            if char == ">" {
                let tagName = parsedTagName(next)
                if tagName == "/" + tag || tagName == tag {
                    let resolvedName = parsedCloseTagName(next)
                    if resolvedName == tag {
                        result += drainContent()
                        result.append(.reasoning(reasoningAccumulated))
                        state = .text
                    } else {
                        result += drainContent()
                        result.append(.reasoning(reasoningAccumulated))
                        contentBuffer += next
                        state = .text
                    }
                } else {
                    result += drainContent()
                    result.append(.reasoning(reasoningAccumulated))
                    contentBuffer += next
                    state = .text
                }
            } else if char == "<" {
                state = .inCloseTag(tag: tag, reasoningAccumulated: reasoningAccumulated + tagAccumulated, tagAccumulated: "<")
            } else if !couldBeCloseTagPrefix(next, expectedTag: tag) {
                if couldBeAnyAllowedCloseTagPrefix(next) {
                    state = .inCloseTag(tag: tag, reasoningAccumulated: reasoningAccumulated, tagAccumulated: next)
                } else {
                    state = .inReasoning(tag: tag, accumulated: reasoningAccumulated + next)
                }
            } else {
                state = .inCloseTag(tag: tag, reasoningAccumulated: reasoningAccumulated, tagAccumulated: next)
            }
        }
    }

    private mutating func drainContent() -> [ReasoningSegment] {
        guard !contentBuffer.isEmpty else { return [] }
        let s = contentBuffer
        contentBuffer = ""
        return [.content(s)]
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
