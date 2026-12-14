import LLMServerModels
import SwiftUI

struct MCPServerCard: View {
    let server: MCPServerConfig
    let diagnostic: MCPServerDiagnostic?
    var onEdit: (() -> Void)?
    var onRequestTools: (() -> Void)?
    let onRemove: () -> Void
    @State var expanded = false

    private var healthState: ServiceIndicatorState? {
        guard let diagnostic else { return nil }
        if diagnostic.connected { return .healthy }
        return diagnostic.lastError != nil ? .unhealthy : .unknown
    }

    var tools: [MCPToolDescriptor] {
        diagnostic?.tools ?? []
    }

    var toolCount: Int {
        diagnostic?.toolCount ?? tools.count
    }

    private var connectedToolSummary: String? {
        guard toolCount > 0 else { return nil }
        let readOnlyCount = tools.count { $0.annotations?.readOnlyHint == true }
        let titledCount = tools.count { !($0.title ?? $0.annotations?.title ?? "").isEmpty }
        let iconCount = tools.count { !($0.icons?.isEmpty ?? true) }
        let parts = [
            readOnlyCount > 0 ? "\(readOnlyCount) read-only" : nil,
            titledCount > 0 ? "\(titledCount) titled" : nil,
            iconCount > 0 ? "\(iconCount) with icons" : nil
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private var detailText: String {
        guard server.transport == .stdio else { return server.url ?? "" }
        let command = server.command ?? ""
        let arguments = server.arguments.joined(separator: " ")
        if command.isEmpty { return arguments }
        return arguments.isEmpty ? command : "\(command) \(arguments)"
    }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            if expanded, tools.isEmpty, toolCount > 0 {
                pendingToolsNotice
            }
            if expanded, !tools.isEmpty {
                expandedToolsList
            }
            Divider().opacity(0.4).padding(.leading, 30)
        }
        .opacity(server.enabled ? 1.0 : 0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(systemName: server.transport == .stdio ? "terminal.fill" : "network")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, alignment: .center)
            summaryColumn
            Spacer(minLength: 8)
            actionButtons
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryColumn: some View {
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
    }

    @ViewBuilder private var actionButtons: some View {
        if toolCount > 0 {
            Button {
                if tools.isEmpty { onRequestTools?() }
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
}
