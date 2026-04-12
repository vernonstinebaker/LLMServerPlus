import LLMServerModels
import SwiftUI

struct MCPServerCard: View {
    let server: MCPServerConfig
    let diagnostic: MCPServerDiagnostic?
    var onEdit: (() -> Void)?
    let onRemove: () -> Void
    @State private var expanded = false

    private var healthState: ServiceIndicatorState? {
        guard let d = diagnostic else { return nil }
        return d.connected ? .healthy : .unhealthy
    }

    private var tools: [MCPToolDescriptor] {
        diagnostic?.tools ?? []
    }

    private var toolCount: Int {
        diagnostic?.toolCount ?? tools.count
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
                }
                Spacer(minLength: 8)
                if toolCount > 0 {
                    Button {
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
                    }
                    .accessibilityIdentifier("mcp.server.edit.\(server.name)")
                    .buttonStyle(.plain)
                    .help("Edit")
                }
                Button { onRemove() } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("mcp.server.delete.\(server.name)")
                .buttonStyle(.plain)
                .help("Remove")
            }
            .padding(.vertical, 9)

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
                                Text(tool.name)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .accessibilityIdentifier("mcp.server.tool.\(server.name).\(tool.name)")
                                if let desc = tool.description, !desc.isEmpty {
                                    Text(desc)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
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
            }

            Divider().opacity(0.4).padding(.leading, 30)
        }
        .opacity(server.enabled ? 1.0 : 0.65)
    }
}
