import LLMServerModels
import ServerCore
import Testing

struct MCPToolSearchIndexTests {
    @Test("exact tool name match beats description-only match")
    func exactToolNameMatchBeatsDescriptionOnlyMatch() {
        let index = MCPToolSearchIndex(tools: [
            .fixture(name: "reminders_search", serverName: "imcp", description: "Search reminders by title"),
            .fixture(name: "notes_lookup", serverName: "notes", description: "Search reminders and tasks across notes")
        ])

        let results = index.search(query: "reminders_search", limit: 5)

        #expect(results.first?.tool.name == "reminders_search")
    }

    @Test("prefix and server name matches contribute to score")
    func prefixAndServerNameMatchesContributeToScore() {
        let index = MCPToolSearchIndex(tools: [
            .fixture(name: "imcp_find_reminders", serverName: "imcp", description: "List tasks"),
            .fixture(name: "calendar_events", serverName: "calendar", description: "Find reminders and calendar events")
        ])

        let results = index.search(query: "imcp reminders", limit: 5)

        #expect(results.first?.tool.name == "imcp_find_reminders")
    }

    @Test("empty query returns empty results")
    func emptyQueryReturnsEmptyResults() {
        let index = MCPToolSearchIndex(tools: [.fixture(
            name: "webdav_list",
            serverName: "webdav",
            description: "List files"
        )])

        let results = index.search(query: "   ", limit: 5)

        #expect(results.isEmpty)
    }

    @Test("server filter limits matches to that namespace")
    func serverFilterLimitsMatchesToThatNamespace() {
        let index = MCPToolSearchIndex(tools: [
            .fixture(name: "webdav_list_files", serverName: "webdav", description: "List files"),
            .fixture(name: "notes_list_pages", serverName: "notes", description: "List pages")
        ])

        let results = index.search(query: "list", limit: 5, server: "notes")

        #expect(results.map(\.tool.name) == ["notes_list_pages"])
    }

    @Test("limit caps the number of ranked results")
    func limitCapsResultCount() {
        let index = MCPToolSearchIndex(tools: [
            .fixture(name: "a_search", serverName: "a", description: "search"),
            .fixture(name: "b_search", serverName: "b", description: "search"),
            .fixture(name: "c_search", serverName: "c", description: "search")
        ])

        let results = index.search(query: "search", limit: 2)

        #expect(results.count == 2)
    }

    @Test("synthetic 200 plus tool query returns stable top five")
    func syntheticLargeToolSetReturnsStableTopFive() {
        let filler = (0 ..< 210).map { index in
            MCPToolSearchDocument.fixture(
                name: "misc_tool_\(index)",
                serverName: "misc",
                description: "Generic utility number \(index)"
            )
        }
        let ranked = [
            MCPToolSearchDocument.fixture(
                name: "imcp_search_reminders",
                serverName: "imcp",
                description: "Search reminders by title and notes"
            ),
            MCPToolSearchDocument.fixture(
                name: "imcp_list_reminders",
                serverName: "imcp",
                description: "List reminders for a list"
            ),
            MCPToolSearchDocument.fixture(
                name: "notes_search_archives",
                serverName: "notes",
                description: "Search archived reminder notes"
            ),
            MCPToolSearchDocument.fixture(
                name: "calendar_search_events",
                serverName: "calendar",
                description: "Search calendar events and reminders"
            ),
            MCPToolSearchDocument.fixture(
                name: "tasks_lookup",
                serverName: "tasks",
                description: "Lookup reminders and tasks"
            )
        ]
        let index = MCPToolSearchIndex(tools: filler + ranked)

        let results = index.search(query: "search reminders", limit: 5)

        #expect(results.count == 5)
        #expect(results.first?.tool.name == "imcp_search_reminders")
        #expect(results.dropFirst().first?.tool.name == "calendar_search_events")
        #expect(Set(results.map(\.tool.name)) == [
            "imcp_search_reminders",
            "calendar_search_events",
            "notes_search_archives",
            "imcp_list_reminders",
            "tasks_lookup"
        ])
    }
}

private extension MCPToolSearchDocument {
    static func fixture(
        name: String,
        serverName: String,
        description: String,
        title: String? = nil,
        annotations: MCPToolDescriptor.Annotations? = nil
    ) -> MCPToolSearchDocument {
        MCPToolSearchDocument(
            tool: MCPToolDescriptor(
                name: name,
                title: title,
                description: description,
                inputSchema: .object(["type": .string("object")]),
                annotations: annotations
            ),
            serverName: serverName
        )
    }
}
