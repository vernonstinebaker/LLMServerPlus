import Foundation
import LLMServerModels

public struct MCPToolSearchDocument: Sendable, Equatable {
    public let tool: MCPToolDescriptor
    public let serverName: String

    public init(tool: MCPToolDescriptor, serverName: String) {
        self.tool = tool
        self.serverName = serverName
    }
}

public struct MCPToolSearchIndex: Sendable {
    private struct SearchableFields {
        let name: String
        let title: String
        let description: String
        let serverName: String
        let allTokens: Set<String>
    }

    private let tools: [MCPToolSearchDocument]

    public init(tools: [MCPToolSearchDocument]) {
        self.tools = tools
    }

    public func search(query: String, limit: Int, server: String? = nil) -> [MCPToolSearchResult] {
        let normalizedQuery = Self.tokens(from: query)
        let cappedLimit = max(0, limit)
        guard !normalizedQuery.isEmpty, cappedLimit > 0 else {
            return []
        }

        return tools
            .filter { matchesServerFilter($0, server: server) }
            .compactMap { document in
                let score = Self.score(document: document, queryTokens: normalizedQuery, rawQuery: query)
                guard score > 0 else {
                    return nil
                }
                return MCPToolSearchResult(tool: document.tool, serverName: document.serverName, score: score)
            }
            .sorted {
                if $0.score == $1.score {
                    return $0.tool.name < $1.tool.name
                }
                return $0.score > $1.score
            }
            .prefix(cappedLimit)
            .map(\.self)
    }

    private func matchesServerFilter(_ document: MCPToolSearchDocument, server: String?) -> Bool {
        guard let server, !server.isEmpty else {
            return true
        }
        return document.serverName.caseInsensitiveCompare(server) == .orderedSame ||
            document.tool.name.hasPrefix(server + "_")
    }

    private static func score(document: MCPToolSearchDocument, queryTokens: [String], rawQuery: String) -> Double {
        let joinedFields = [
            document.tool.name,
            document.tool.title,
            document.tool.description,
            document.serverName
        ]
        .compactMap(\.self)
        .joined(separator: " ")

        let fields = SearchableFields(
            name: document.tool.name.lowercased(),
            title: document.tool.title?.lowercased() ?? "",
            description: document.tool.description?.lowercased() ?? "",
            serverName: document.serverName.lowercased(),
            allTokens: Set(tokens(from: joinedFields))
        )
        let normalizedRawQuery = rawQuery.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let exactScore = phraseScore(normalizedRawQuery: normalizedRawQuery, fields: fields)
        let tokenMatchScore = queryTokens.reduce(into: 0.0) { partial, token in
            partial += tokenScore(token: token, fields: fields)
        }
        return exactScore + tokenMatchScore
    }

    private static func phraseScore(normalizedRawQuery: String, fields: SearchableFields) -> Double {
        var score = 0.0
        if fields.name == normalizedRawQuery { score += 100 }
        if fields.title == normalizedRawQuery { score += 80 }
        if fields.name.contains(normalizedRawQuery) { score += 30 }
        if fields.title.contains(normalizedRawQuery) { score += 20 }
        if fields.description.contains(normalizedRawQuery) { score += 12 }
        if fields.serverName.contains(normalizedRawQuery) { score += 18 }
        return score
    }

    private static func tokenScore(token: String, fields: SearchableFields) -> Double {
        var score = 0.0
        if fields.name == token { score += 50 }
        if fields.name.contains(token) { score += 16 }
        if fields.title.contains(token) { score += 12 }
        if fields.description.contains(token) { score += 8 }
        if fields.serverName.contains(token) { score += 10 }
        if fields.allTokens.contains(token) { score += 4 }
        return score
    }

    private static func tokens(from text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "_" }
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
