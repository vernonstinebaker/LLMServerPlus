import AppKit
import SwiftUI
import LLMServerModels

public enum SettingsTab: String, CaseIterable, Identifiable {
    case server = "Server"
    case providers = "Providers"
    case mcp = "MCP"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .server: return "network"
        case .providers: return "cloud"
        case .mcp: return "server.rack"
        }
    }

    public var description: String {
        switch self {
        case .server: return "Networking and storage"
        case .providers: return "Remote provider connections and API credentials"
        case .mcp: return "Connected MCP servers and bridge routing"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var selectedTab: SettingsTab = .server
    @State private var sidebarCollapsed = false
    @Namespace private var sidebarNamespace

    public init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            divider
            contentArea
        }
        .frame(minWidth: 780, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var sidebar: some View {
        VStack(alignment: sidebarCollapsed ? .center : .leading, spacing: 0) {
            collapseToggle
            if !sidebarCollapsed { branding }
            itemList
            Spacer(minLength: 0)
        }
        .padding(.top, 26)
        .padding(.bottom, 16)
        .padding(.horizontal, sidebarCollapsed ? 8 : 12)
        .frame(width: sidebarCollapsed ? 64 : 220)
        .background(.ultraThinMaterial)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: sidebarCollapsed)
    }

    private var collapseToggle: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                sidebarCollapsed.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: sidebarCollapsed ? 44 : 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(0.04))
                )
        }
        .buttonStyle(.plain)
        .help(sidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar")
        .frame(maxWidth: .infinity, alignment: sidebarCollapsed ? .center : .trailing)
        .padding(.bottom, sidebarCollapsed ? 12 : 8)
    }

    private var branding: some View {
        HStack(spacing: 10) {
            Image(systemName: "hexagon.2.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.gradient)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text("Settings")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("LLMServerPlus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 16)
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(
                alignment: sidebarCollapsed ? .center : .leading,
                spacing: 4
            ) {
                ForEach(SettingsTab.allCases) { tab in
                    SidebarItemView(
                        tab: tab,
                        isSelected: selectedTab == tab,
                        isCollapsed: sidebarCollapsed,
                        namespace: sidebarNamespace
                    ) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedTab = tab
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
            .ignoresSafeArea(edges: .top)
    }

    private var contentArea: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(title: selectedTab.rawValue, description: selectedTab.description)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let lastError = viewModel.lastError, !lastError.isEmpty {
                        InlineErrorView(message: lastError)
                    }

                    switch selectedTab {
                    case .server: serverContent
                    case .providers: providersContent
                    case .mcp: mcpContent
                    }
                }
                .padding(22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var serverContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(title: "Server", icon: "network") {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSubsection(label: "Network") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Port", hint: "Default is 5801") {
                                StyledSettingsTextField(text: $viewModel.editablePort, placeholder: "5801")
                            }

                            SettingsField(label: "Listen Host", hint: "Use 127.0.0.1 for local only or 0.0.0.0 for LAN") {
                                StyledSettingsTextField(text: $viewModel.editableListenHost, placeholder: "127.0.0.1")
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Storage") {
                        SettingsField(label: "Models Directory", hint: "Folder that contains local MLX model directories") {
                            DirectoryPickerField(path: $viewModel.editableModelsDirectory)
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Features") {
                        SettingsToggle(
                            title: "Enable MCP bridge",
                            description: "Expose configured MCP tools through the server endpoints.",
                            isOn: $viewModel.editableMCPEnabled
                        )
                    }
                }
            }

            HStack {
                Button("Save Settings") {
                    do {
                        try viewModel.saveSettings()
                    } catch {
                        viewModel.lastError = error.localizedDescription
                    }
                }
                .buttonStyle(SettingsButtonStyle(isPrimary: true))
                Spacer()
            }
        }
    }

    private var providersContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(title: "Providers", icon: "cloud") {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSubsection(label: "Configured") {
                        VStack(alignment: .leading, spacing: 10) {
                            if viewModel.config.providers.isEmpty {
                                SettingsEmptyState(
                                    title: "No providers configured",
                                    subtitle: "Add a remote OpenAI-compatible or Anthropic-compatible provider.",
                                    systemImage: "cloud.slash"
                                )
                            } else {
                                ForEach(viewModel.config.providers, id: \.name) { provider in
                                    ProviderCard(title: provider.name, detail: provider.baseURL, badge: "Remote") {
                                        try? viewModel.removeProvider(name: provider.name)
                                    }
                                }
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Add Provider") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Provider Name", hint: "Used as the model namespace prefix") {
                                StyledSettingsTextField(text: $viewModel.editableProviderName, placeholder: "openrouter")
                            }

                            SettingsField(label: "Base URL", hint: "Example: https://openrouter.ai/api/v1") {
                                StyledSettingsTextField(text: $viewModel.editableProviderURL, placeholder: "https://openrouter.ai/api/v1")
                            }

                            SettingsField(label: "API Key", hint: "Stored securely in the keychain") {
                                StyledSecureSettingsTextField(text: $viewModel.editableProviderKey, placeholder: "sk-...")
                            }

                            HStack {
                                Button("Add Provider") {
                                    do {
                                        try viewModel.addProvider()
                                    } catch {
                                        viewModel.lastError = error.localizedDescription
                                    }
                                }
                                .buttonStyle(SettingsButtonStyle(isPrimary: true))
                                Spacer()
                            }
                        }
                    }
                }
            }
        }
    }

    private var mcpContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(title: "MCP", icon: "server.rack") {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSubsection(label: "Configured") {
                        VStack(alignment: .leading, spacing: 10) {
                            if viewModel.config.mcpServers.isEmpty {
                                SettingsEmptyState(
                                    title: "No MCP servers configured",
                                    subtitle: "Add stdio or HTTP MCP servers to expose more tools.",
                                    systemImage: "server.rack"
                                )
                            } else {
                                ForEach(viewModel.config.mcpServers, id: \.name) { server in
                                    ProviderCard(
                                        title: server.name,
                                        detail: server.transport == .stdio ? (server.command ?? "") : (server.url ?? ""),
                                        badge: server.transport == .stdio ? "stdio" : "http"
                                    ) {
                                        try? viewModel.removeMCPServer(name: server.name)
                                    }
                                }
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Add Server") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Transport") {
                                Picker("Transport", selection: $viewModel.editableMCPTransport) {
                                    Text("stdio").tag(MCPServerConfig.Transport.stdio)
                                    Text("http").tag(MCPServerConfig.Transport.streamableHTTP)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                            }

                            SettingsField(label: "Name") {
                                StyledSettingsTextField(text: $viewModel.editableMCPName, placeholder: "playwright")
                            }

                            if viewModel.editableMCPTransport == .stdio {
                                SettingsField(label: "Command", hint: "Executable path used to launch the MCP server") {
                                    StyledSettingsTextField(text: $viewModel.editableMCPCommand, placeholder: "~/bin/webdav-mcp")
                                }
                            } else {
                                SettingsField(label: "URL", hint: "Streamable HTTP endpoint for the MCP server") {
                                    StyledSettingsTextField(text: $viewModel.editableMCPURL, placeholder: "http://vdsmini:8931/mcp")
                                }
                            }

                            HStack {
                                Button("Add MCP Server") {
                                    do {
                                        try viewModel.addMCPServer()
                                    } catch {
                                        viewModel.lastError = error.localizedDescription
                                    }
                                }
                                .buttonStyle(SettingsButtonStyle(isPrimary: true))
                                Spacer()
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SidebarItemView: View {
    let tab: SettingsTab
    let isSelected: Bool
    let isCollapsed: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            if isCollapsed {
                collapsedContent
            } else {
                expandedContent
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }

    private var collapsedContent: some View {
        ZStack {
            Image(systemName: tab.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
        .frame(width: 44, height: 40)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    isSelected
                        ? Color.accentColor.opacity(0.12)
                        : (isHovering ? Color.primary.opacity(0.04) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.accentColor.opacity(0.25) : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .help(tab.rawValue)
    }

    private var expandedContent: some View {
        HStack(spacing: 10) {
            Image(systemName: tab.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 24)

            Text(tab.rawValue)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular, design: .rounded))
                .foregroundStyle(isSelected ? .primary : .secondary)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.accentColor.opacity(0.12))
                        .matchedGeometryEffect(id: "settings_selection", in: namespace)
                } else if isHovering {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                }
            }
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
