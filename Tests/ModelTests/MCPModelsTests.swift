import Foundation
import LLMServerModels
import Testing

struct MCPModelsTests {
    @Test("MCPToolDescriptor encodes richer metadata fields")
    func toolDescriptorEncodesMetadata() throws {
        let descriptor = MCPToolDescriptor(
            name: "demo_echo",
            title: "Echo Tool",
            description: "Echo text back",
            inputSchema: .object(["type": .string("object")]),
            outputSchema: .object(["type": .string("object")]),
            annotations: .init(readOnlyHint: true, openWorldHint: false),
            icons: [.init(src: "https://example.com/icon.png", mimeType: "image/png")],
            meta: .object(["vendor.example/source": .string("test")])
        )

        let data = try JSONCoding.encode(descriptor)
        let decoded = try JSONCoding.decode(MCPToolDescriptor.self, from: data)

        #expect(decoded == descriptor)
    }

    @Test("MCPCallResponse preserves structured content and meta fields")
    func callResponseEncodesStructuredContentAndMeta() throws {
        let response = MCPCallResponse(
            content: [.init(
                type: "text",
                text: "ok",
                annotations: .init(audience: ["assistant"], priority: 0.8),
                meta: .object(["vendor.example/content": .string("text")])
            )],
            isError: false,
            structuredContent: .object(["ok": .bool(true)]),
            meta: .object(["vendor.example/response": .string("meta")])
        )

        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(MCPCallResponse.self, from: data)

        #expect(decoded == response)
    }

    @Test("MCPToolSearchResponse round-trips ranked results")
    func searchResponseRoundTrip() throws {
        let response = MCPToolSearchResponse(
            query: "search reminders",
            results: [
                MCPToolSearchResult(
                    tool: MCPToolDescriptor(
                        name: "imcp_search_reminders",
                        title: "Search Reminders",
                        description: "Find reminder items",
                        inputSchema: .object(["type": .string("object")]),
                        annotations: .init(readOnlyHint: true)
                    ),
                    serverName: "imcp",
                    score: 42
                )
            ]
        )

        let data = try JSONCoding.encode(response)
        let decoded = try JSONCoding.decode(MCPToolSearchResponse.self, from: data)

        #expect(decoded == response)
    }
}
