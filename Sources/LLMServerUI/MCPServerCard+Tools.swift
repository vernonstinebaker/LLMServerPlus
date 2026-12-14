import LLMServerModels
import SwiftUI

extension MCPServerCard {
    var pendingToolsNotice: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.4).padding(.leading, 30)
            HStack(spacing: 8) {
                Image(systemName: "wrench")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text("Tool details unavailable — requesting them now")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("mcp.server.tool.pending.\(server.name)")
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
    }

    var expandedToolsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().opacity(0.4).padding(.leading, 30)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tools, id: \.name) { tool in
                    toolRow(tool)
                    Divider().opacity(0.3).padding(.leading, 34)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func toolRow(_ tool: MCPToolDescriptor) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wrench")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title ?? tool.annotations?.title ?? tool.name)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .accessibilityIdentifier("mcp.server.tool.\(server.name).\(tool.name)")
                if let title = tool.title ?? tool.annotations?.title, title != tool.name {
                    Text(tool.name)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if let desc = tool.description, !desc.isEmpty {
                    Text(desc)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                let summary = metadataSummary(for: tool)
                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func metadataSummary(for tool: MCPToolDescriptor) -> String {
        var parts: [String] = []
        if tool.annotations?.readOnlyHint == true { parts.append("read-only") }
        if tool.annotations?.destructiveHint == true { parts.append("destructive") }
        if tool.annotations?.idempotentHint == true { parts.append("idempotent") }
        if tool.annotations?.openWorldHint == true { parts.append("open-world") }
        if tool.outputSchema != nil { parts.append("typed output") }
        if !(tool.icons?.isEmpty ?? true) { parts.append("icon") }
        return parts.joined(separator: " • ")
    }
}
