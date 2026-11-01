import LLMServerModels
import SwiftUI

struct MCPServerCard: View {
    let server: MCPServerConfig
    let diagnostic: MCPServerDiagnostic?
    var onEdit: (() -> Void)?
    /// Requests a full tool catalog refresh when the card only holds a count.
    var onRequestTools: (() -> Void)?
    let onRemove: () -> Void
    @State private var expanded = false

    private var healthState: ServiceIndicatorState? {
        guard let d = diagnostic else { return nil }
        if d.connected {
            return .healthy
        }
        if d.lastError != nil {
            return .unhealthy
        }
        return .unknown
    }

    private var tools: [MCPToolDescriptor] {
        diagnostic?.tools ?? []
    }

    private var toolCount: Int {
        diagnostic?.toolCount ?? tools.count
    }

    private var connectedToolSummary: String? {
        guard toolCount > 0 else { return nil }
        let readOnlyCount = tools.reduce(into: 0) { count, tool in
            if tool.annotations?.readOnlyHint == true {
                count += 1
            }
        }
        let titledCount = tools.reduce(into: 0) { count, tool in
            if let title = tool.title ?? tool.annotations?.title, !title.isEmpty {
                count += 1
            }
        }
        let iconCount = tools.reduce(into: 0) { count, tool in
            if !(tool.icons?.isEmpty ?? true) {
                count += 1
            }
        }
        let parts = [
            readOnlyCount > 0 ? "\(readOnlyCount) read-only" : nil,
            titledCount > 0 ? "\(titledCount) titled" : nil,
            iconCount > 0 ? "\(iconCount) with icons" : nil
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private var detailText: String {
        if server.transport == .stdio {
            let command = server.command ?? ""
            let arguments = server.arguments.joined(separator: " ")
            if command.isEmpty {
                return arguments
            }
            if arguments.isEmpty {
                return command
            }
            return "\(command) \(arguments)"
        }
        return server.url ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: server.transport == .stdio ? "terminal.fill" : "network")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, alignment: .center)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(server.name)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        TagBadge(text: server.transport == .stdio ? "stdio" : "http")
                        if !server.enabled {
                            TagBadge(text: "disabled")
                        }
                        if let state = healthState {
                            ServiceDot(state: state)
                        }
                    }
                    if !detailText.isEmpty {
                        Text(detailText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let connectedToolSummary {
                        Text(connectedToolSummary)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 8)
                if toolCount > 0 {
                    Button {
                        if tools.isEmpty {
                            onRequestTools?()
                        }
                        withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(toolCount)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .animation(.easeInOut(duration: 0.18), value: expanded)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .frame(minWidth: 38, minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("mcp.server.disclosure.\(server.name)")
                    .buttonStyle(.plain)
                    .help("\(toolCount) tools")
                }
                if let onEdit {
                    Button { onEdit() } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("mcp.server.edit.\(server.name)")
                    .buttonStyle(.plain)
                    .help("Edit")
                }
                Button { onRemove() } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("mcp.server.delete.\(server.name)")
                .buttonStyle(.plain)
                .help("Remove")
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)

            if expanded, tools.isEmpty, toolCount > 0 {
                Divider().opacity(0.4).padding(.leading, 30)
                HStack(spacing: 8) {
                    Image(systemName: "wrench")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text("Tool details unavailable — requesting them now")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(
                            "mcp.server.tool.pending.\(server.name)"
                        )
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }

            if expanded, !tools.isEmpty {
                Divider().opacity(0.4).padding(.leading, 30)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tools, id: \.name) { tool in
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
                                let metadataSummary = metadataSummary(for: tool)
                                if !metadataSummary.isEmpty {
                                    Text(metadataSummary)
                                        .font(.system(size: 9, weight: .medium, design: .rounded))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        Divider().opacity(0.3).padding(.leading, 34)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider().opacity(0.4).padding(.leading, 30)
        }
        .opacity(server.enabled ? 1.0 : 0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metadataSummary(for tool: MCPToolDescriptor) -> String {
        var parts: [String] = []
        if tool.annotations?.readOnlyHint == true {
            parts.append("read-only")
        }
        if tool.annotations?.destructiveHint == true {
            parts.append("destructive")
        }
        if tool.annotations?.idempotentHint == true {
            parts.append("idempotent")
        }
        if tool.annotations?.openWorldHint == true {
            parts.append("open-world")
        }
        if tool.outputSchema != nil {
            parts.append("typed output")
        }
        if !(tool.icons?.isEmpty ?? true) {
            parts.append("icon")
        }
        return parts.joined(separator: " • ")
    }
}
