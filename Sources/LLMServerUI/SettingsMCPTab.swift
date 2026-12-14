import AppKit
import LLMServerModels
import SwiftUI

private enum MCPServerSheetMode: Identifiable {
    case add
    case edit(MCPServerConfig)

    var id: String {
        switch self {
        case .add: "add"
        case let .edit(server): "edit:\(server.id.uuidString)"
        }
    }

    var editingServer: MCPServerConfig? {
        switch self {
        case .add: nil
        case let .edit(server): server
        }
    }
}

struct MCPSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var sheetMode: MCPServerSheetMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(
                title: "Connect Clients",
                icon: "link",
                description: "Configure Streamable HTTP clients with this endpoint."
            ) {
                HStack(spacing: 10) {
                    Image(systemName: "network")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(viewModel.mcpConnectionEndpoint)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("mcp.connection.endpoint")
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.mcpConnectionEndpoint, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy MCP endpoint")
                    .accessibilityIdentifier("mcp.connection.copy")
                    .help("Copy MCP endpoint")
                }
                .padding(12)
                .background { InputSurface(cornerRadius: 12) }

                Text(
                    "For a client on another device, replace 127.0.0.1 with the server's reachable hostname or IP address."
                )
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            }

            SettingsSubsection(label: "Configured") {
                VStack(alignment: .leading, spacing: 0) {
                    if viewModel.config.mcpServers.isEmpty {
                        SettingsEmptyState(
                            title: "No MCP servers configured",
                            subtitle: "Add stdio or HTTP MCP servers to expose more tools.",
                            systemImage: "wrench.and.screwdriver"
                        )
                    } else {
                        ForEach(viewModel.config.mcpServers, id: \.name) { server in
                            MCPServerCard(
                                server: server,
                                diagnostic: viewModel.mcpDiagnostics.first { $0.name == server.name },
                                onEdit: { sheetMode = .edit(server) },
                                onRequestTools: {
                                    Task { await viewModel.refreshMCPDiagnostics(forceConnect: true) }
                                },
                                onRemove: {
                                    Task { try? await viewModel.removeMCPServer(name: server.name) }
                                }
                            )
                        }
                    }
                    HStack {
                        Button {
                            sheetMode = .add
                        } label: {
                            Label("Add MCP Server", systemImage: "plus")
                        }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                        Spacer()
                    }
                    .padding(.top, 10)
                }
            }
        }
        .sheet(item: $sheetMode) { mode in
            MCPServerFormSheet(
                editing: mode
                    .editingServer
            ) { name, transport, command, arguments, url, toolPrefix, environment, headers, enabled in
                try await viewModel.upsertMCPServer(MCPServerDraft(
                    editingName: mode.editingServer?.name,
                    name: name,
                    transport: transport,
                    command: command,
                    arguments: arguments,
                    url: url,
                    toolPrefix: toolPrefix,
                    environment: environment,
                    headers: headers,
                    enabled: enabled
                ))
            }
        }
    }
}
