import Testing
import LLMServerCLI

@Suite("CLI Parsing Tests")
struct CLITests {
    @Test("parse serve options")
    func parseServeOptions() {
        let command = CLI.parse(["llmserverplus", "serve", "--port", "8080", "--models-dir", "/tmp/models", "--expose"])
        #expect(command == .serve(port: 8080, modelsDir: "/tmp/models", expose: true))
    }

    @Test("parse provider add long form")
    func parseProviderAddLongForm() {
        let command = CLI.parse(["llmserverplus", "provider", "add", "openai", "--url", "https://api.openai.com/v1", "--key", "sk-test"])
        #expect(command == .providerAdd(name: "openai", url: "https://api.openai.com/v1", key: "sk-test"))
    }

    @Test("parse provider commands")
    func parseProviderCommands() {
        #expect(CLI.parse(["llmserverplus", "providers"]) == .providers)
        #expect(CLI.parse(["llmserverplus", "provider", "remove", "openai"]) == .providerRemove(name: "openai"))
        #expect(CLI.parse(["llmserverplus", "provider", "test", "gemini"]) == .providerTest(name: "gemini"))
    }

    @Test("unknown command falls back to help")
    func unknownCommandFallsBackToHelp() {
        #expect(CLI.parse(["llmserverplus", "bogus"]) == .help)
    }
}
