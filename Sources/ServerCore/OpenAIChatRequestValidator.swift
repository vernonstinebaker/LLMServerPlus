import Foundation
import LLMServerModels

enum OpenAIChatRequestValidator {
    static func validate(_ request: OpenAIModels.ChatCompletionRequest) -> String? {
        let tools = request.tools ?? []
        for (index, tool) in tools.enumerated() {
            if tool.type != "function" {
                return "Invalid tool type '\(tool.type)' at tools[\(index)]: expected 'function'"
            }
            if tool.function.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "Invalid tool at tools[\(index)]: function.name must be non-empty"
            }
        }

        switch request.toolChoice {
        case .some(.required):
            if tools.isEmpty {
                return "tool_choice 'required' requires at least one tool definition"
            }
        case let .some(.specific(specific)):
            if specific.type != "function" {
                return "Invalid tool_choice type '\(specific.type)': expected 'function'"
            }
            let targetName = specific.function.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if targetName.isEmpty {
                return "Invalid tool_choice: function.name must be non-empty"
            }
            if !tools.contains(where: { $0.function.name == specific.function.name }) {
                return "tool_choice references unknown function '\(specific.function.name)'"
            }
        case .some(.auto), .some(.none), nil:
            break
        }

        return nil
    }
}
