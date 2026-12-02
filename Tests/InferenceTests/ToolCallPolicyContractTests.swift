@testable import Inference
import MLXLMCommon
import Testing

@Suite("Tool-call policy contract")
struct ToolCallPolicyContractTests {
    @Test("the served engine surfaces undeclared calls to the client")
    func servedPolicySurfacesUndeclared() {
        #expect(MLXGenerationBackend.generationToolCallPolicy.authorization == .surfaceToClient)
    }

    @Test("the library default stays reject-undeclared")
    func libraryDefaultRejects() {
        #expect(ToolCallPolicy().authorization == .rejectUndeclared)
    }
}
