import Foundation
import LLMServerUI
import Testing

struct LocalModelInfoTests {
    @Test("provider is the first path component of the model id")
    func providerUsesFirstSlash() {
        let model = LocalModelInfo(
            id: "OpenCode Go/kimi-k3",
            name: "OpenCode Go/kimi-k3",
            path: "",
            sizeBytes: 0
        )
        #expect(model.provider == "OpenCode Go")
        #expect(model.shortName == "kimi-k3")
    }

    @Test("provider keeps spaced names when upstream ids already contain a slash")
    func providerKeepsSpacedNameWithNestedSlash() {
        let model = LocalModelInfo(
            id: "Command Code/deepseek/deepseek-v4-flash",
            name: "Command Code/deepseek/deepseek-v4-flash",
            path: "",
            sizeBytes: 0
        )
        #expect(model.provider == "Command Code")
        #expect(model.shortName == "deepseek/deepseek-v4-flash")
    }

    @Test("provider is Other when the id has no slash")
    func providerOtherWithoutSlash() {
        let model = LocalModelInfo(id: "gpt-4o", name: "gpt-4o", path: "", sizeBytes: 0)
        #expect(model.provider == "Other")
        #expect(model.shortName == "gpt-4o")
    }
}
