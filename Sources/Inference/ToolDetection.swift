import Foundation
import LLMServerModels

public enum ToolDetection {
    public static func detectInlineToolCall(
        in text: String,
        tools: [OpenAIModels.ToolDefinition]
    ) -> (String, String)? {
        guard !tools.isEmpty, !text.isEmpty else { return nil }

        let window = String(text.suffix(5000))
        let toolNames = Set(tools.map(\.function.name))

        if
            let openRange = window.range(of: "<tool_call>"),
            let closeRange = window.range(of: "</tool_call>"),
            openRange.upperBound <= closeRange.lowerBound
        {
            let inner = String(window[openRange.upperBound ..< closeRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let toolCall = extractToolCall(fromJSON: inner), toolNames.contains(toolCall.0) {
                return toolCall
            }
            if let toolCall = extractGLMToolCall(from: inner), toolNames.contains(toolCall.0) {
                return toolCall
            }
        }

        if let toolCall = extractXMLAttributes(fromXML: window), toolNames.contains(toolCall.0) {
            return toolCall
        }

        let openCount = window.components(separatedBy: "<tool_call>").count - 1
        let closeCount = window.components(separatedBy: "</tool_call>").count - 1
        if openCount > closeCount {
            return nil
        }

        for name in toolNames {
            if
                let range = window.range(of: #"\"name\"\s*:\s*\"\#(name)\""#, options: [.regularExpression])
                ?? window.range(of: #"\"tool_name\"\s*:\s*\"\#(name)\""#, options: [.regularExpression]),
                let jsonRange = findEnclosingJSONObject(around: range.lowerBound, in: window)
            {
                let candidate = String(window[jsonRange])
                if let toolCall = extractToolCall(fromJSON: candidate), toolNames.contains(toolCall.0) {
                    return toolCall
                }
            }
        }

        return nil
    }

    private static func findEnclosingJSONObject(
        around index: String.Index,
        in text: String
    ) -> Range<String.Index>? {
        var startPositions: [String.Index] = []
        var cursor = index

        while cursor > text.startIndex {
            cursor = text.index(before: cursor)
            if text[cursor] == "{" {
                startPositions.append(cursor)
            }
            if startPositions.count > 4096 {
                break
            }
        }

        for start in startPositions {
            if let end = matchJSONObjectEnd(from: start, in: text), start <= index, index < end {
                return start ..< end
            }
        }

        return nil
    }

    private static func matchJSONObjectEnd(
        from start: String.Index,
        in text: String
    ) -> String.Index? {
        var depth = 0
        var inString = false
        var escaped = false
        var cursor = start

        while cursor < text.endIndex {
            let character = text[cursor]

            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == #"""# {
                    inString = false
                }
            } else if character == #"""# {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return text.index(after: cursor)
                }
            }

            cursor = text.index(after: cursor)
        }

        return nil
    }

    private static func extractGLMToolCall(from inner: String) -> (String, String)? {
        let nameEnd: String.Index = if let firstTag = inner.range(of: "<arg_key>") {
            firstTag.lowerBound
        } else if let firstTag = inner.range(of: "<") {
            firstTag.lowerBound
        } else {
            inner.endIndex
        }

        let name = String(inner[inner.startIndex ..< nameEnd])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !name.isEmpty else { return nil }

        guard
            let keyRegex = try? NSRegularExpression(pattern: "(?s)<arg_key>(.*?)</arg_key>"),
            let valueRegex = try? NSRegularExpression(pattern: "(?s)<arg_value>(.*?)</arg_value>") else
        {
            return (name, "{}")
        }

        let fullRange = NSRange(inner.startIndex..., in: inner)
        let keyMatches = keyRegex.matches(in: inner, range: fullRange)
        let valueMatches = valueRegex.matches(in: inner, range: fullRange)

        guard keyMatches.count == valueMatches.count, !keyMatches.isEmpty else {
            return (name, "{}")
        }

        var arguments: [String: Any] = [:]
        for (keyMatch, valueMatch) in zip(keyMatches, valueMatches) {
            guard
                let keyRange = Range(keyMatch.range(at: 1), in: inner),
                let valueRange = Range(valueMatch.range(at: 1), in: inner) else { continue }
            let key = String(inner[keyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValue = String(inner[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if
                let data = rawValue.data(using: .utf8),
                let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
            {
                arguments[key] = parsed
            } else {
                arguments[key] = rawValue
            }
        }

        guard
            let data = try? JSONSerialization.data(withJSONObject: arguments),
            let argsJSON = String(data: data, encoding: .utf8) else
        {
            return (name, "{}")
        }

        return (name, argsJSON)
    }

    private static func extractToolCall(fromJSON jsonText: String) -> (String, String)? {
        guard
            let data = jsonText.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            return nil
        }

        if let function = object["function"] as? [String: Any], let name = function["name"] as? String {
            if let argsString = function["arguments"] as? String {
                return (name, argsString)
            }
            if
                let arguments = function["arguments"],
                let argsData = try? JSONSerialization.data(withJSONObject: arguments),
                let argsJSON = String(data: argsData, encoding: .utf8)
            {
                return (name, argsJSON)
            }
        }

        if let name = object["tool_name"] as? String {
            if let argsString = object["arguments"] as? String {
                return (name, argsString)
            }
            if
                let arguments = object["arguments"],
                let argsData = try? JSONSerialization.data(withJSONObject: arguments),
                let argsJSON = String(data: argsData, encoding: .utf8)
            {
                return (name, argsJSON)
            }
        }

        if let name = object["name"] as? String {
            if let argsString = object["arguments"] as? String {
                return (name, argsString)
            }
            if
                let arguments = object["arguments"],
                let argsData = try? JSONSerialization.data(withJSONObject: arguments),
                let argsJSON = String(data: argsData, encoding: .utf8)
            {
                return (name, argsJSON)
            }
        }

        return nil
    }

    private static func extractXMLAttributes(fromXML xmlText: String) -> (String, String)? {
        guard
            let functionRegex = try? NSRegularExpression(pattern: "(?s)<function=([^>]+)>(.*?)</function>"),
            let match = functionRegex.firstMatch(in: xmlText, range: NSRange(xmlText.startIndex..., in: xmlText)),
            let nameRange = Range(match.range(at: 1), in: xmlText),
            let bodyRange = Range(match.range(at: 2), in: xmlText) else
        {
            return nil
        }

        let name = String(xmlText[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = String(xmlText[bodyRange])

        guard let parameterRegex = try? NSRegularExpression(pattern: "(?s)<parameter=([^>]+)>(.*?)</parameter>") else {
            return nil
        }

        let matches = parameterRegex.matches(in: body, range: NSRange(body.startIndex..., in: body))
        var arguments: [String: Any] = [:]

        for parameterMatch in matches {
            guard
                let keyRange = Range(parameterMatch.range(at: 1), in: body),
                let valueRange = Range(parameterMatch.range(at: 2), in: body) else
            {
                continue
            }

            let key = String(body[keyRange])
            let value = String(body[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)

            if
                let data = value.data(using: .utf8),
                let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
            {
                arguments[key] = parsed
            } else {
                arguments[key] = value
            }
        }

        guard
            let data = try? JSONSerialization.data(withJSONObject: arguments),
            let argsJSON = String(data: data, encoding: .utf8) else
        {
            return nil
        }

        return (name, argsJSON)
    }
}
