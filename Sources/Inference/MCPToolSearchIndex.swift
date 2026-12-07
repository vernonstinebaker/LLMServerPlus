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
    private let tools: [MCPToolSearchDocument]

    public init(tools: [MCPToolSearchDocument]) {
        self.tools = tools
    }

    public func search(query: String, limit: Int, server: String? = nil) -> [MCPToolSearchResult] {
        let normalizedQuery = Self.tokens(from: query)
        guard !normalizedQuery.isEmpty else {
            return []
        }

        let cappedLimit = max(0, limit)
        guard cappedLimit > 0 else {
            return []
        }

        let filteredTools = tools.filter { document in
            guard let server, !server.isEmpty else {
                return true
            }
            return document.serverName.caseInsensitiveCompare(server) == .orderedSame ||
                document.tool.name.hasPrefix(server + "_")
        }

        return filteredTools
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

    private static func score(document: MCPToolSearchDocument, queryTokens: [String], rawQuery: String) -> Double {
        let name = document.tool.name.lowercased()
        let title = document.tool.title?.lowercased() ?? ""
        let description = document.tool.description?.lowercased() ?? ""
        let serverName = document.serverName.lowercased()
        let allTokens = Set(
            tokens(
                from: [
                    document.tool.name,
                    document.tool.title,
                    document.tool.description,
                    document.serverName
                ]
                .compactMap(\.self)
                .joined(separator: " ")
            )
        )
        let normalizedRawQuery = rawQuery.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let exactAndPhraseScore = phraseScore(
            normalizedRawQuery: normalizedRawQuery,
            name: name,
            title: title,
            description: description,
            serverName: serverName
        )
        let tokenMatchScore = queryTokens.reduce(into: 0.0) { partial, token in
            partial += tokenScore(
                token: token,
                name: name,
                title: title,
                description: description,
                serverName: serverName,
                allTokens: allTokens
            )
        }

        return exactAndPhraseScore + tokenMatchScore
    }

    private static func phraseScore(
        normalizedRawQuery: String,
        name: String,
        title: String,
        description: String,
        serverName: String
    ) -> Double {
        var score = 0.0
        if name == normalizedRawQuery {
            score += 100
        }
        if title == normalizedRawQuery {
            score += 80
        }
        if name.contains(normalizedRawQuery) {
            score += 30
        }
        if title.contains(normalizedRawQuery) {
            score += 20
        }
        if description.contains(normalizedRawQuery) {
            score += 12
        }
        if serverName.contains(normalizedRawQuery) {
            score += 18
        }
        return score
    }

    private static func tokenScore(
        token: String,
        name: String,
        title: String,
        description: String,
        serverName: String,
        allTokens: Set<String>
    ) -> Double {
        var score = 0.0
        if name == token {
            score += 50
        }
        if name.contains(token) {
            score += 16
        }
        if title.contains(token) {
            score += 12
        }
        if description.contains(token) {
            score += 8
        }
        if serverName.contains(token) {
            score += 10
        }
        if allTokens.contains(token) {
            score += 4
        }
        return score
    }

    private static func tokens(from text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "_" }
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
