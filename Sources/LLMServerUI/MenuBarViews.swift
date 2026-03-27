import AppKit
import SwiftUI
import LLMServerModels

@MainActor
public protocol MenuBarActionPerforming: AnyObject {
    func startServerFromUI()
    func stopServerFromUI()
}

public struct MenuBarRootView: View {
    private static let panelWidth: CGFloat = 840
    private static let panelHeight: CGFloat = 720

    @ObservedObject var viewModel: MenuBarViewModel
    let actions: any MenuBarActionPerforming

    public init(viewModel: MenuBarViewModel, actions: any MenuBarActionPerforming) {
        self.viewModel = viewModel
        self.actions = actions
    }

    public var body: some View {
        Group {
            if viewModel.needsOnboarding {
                OnboardingView(viewModel: viewModel)
            } else {
                MenuBarContentView(viewModel: viewModel, actions: actions)
            }
        }
        .frame(width: Self.panelWidth, height: Self.panelHeight)
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(nsColor: .windowBackgroundColor),
                        Color(nsColor: .underPageBackgroundColor)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.7)
            }
        }
    }
}

private enum MenuBarSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case server = "Server"
    case providers = "Providers"
    case mcp = "MCP"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "bolt.circle"
        case .server: return "network"
        case .providers: return "cloud"
        case .mcp: return "server.rack"
        }
    }

    var description: String {
        switch self {
        case .overview: return ""
        case .server: return "Networking, storage, and bridge settings"
        case .providers: return "Remote provider connections and API credentials"
        case .mcp: return "Connected MCP servers and bridge routing"
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var port: String
    @State private var expose = false

    init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
        _port = State(initialValue: viewModel.editablePort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(
                title: "Welcome to LLMServerPlus",
                description: "Point the app at your model folder and choose how the local server should listen."
            ) {
                StatusPill(title: "Setup", color: .blue, systemImage: "sparkles")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SettingsSection(
                        title: "Getting Started",
                        icon: "sparkles",
                        description: "Match the clean Osaurus setup flow: configure the essentials first, then refine details later."
                    ) {
                        VStack(alignment: .leading, spacing: 16) {
                            SettingsField(label: "Models Directory", hint: "Folder that contains your local MLX model directories") {
                                DirectoryPickerField(path: $viewModel.editableModelsDirectory)
                            }

                            SettingsField(label: "Port", hint: "Default OpenAI-compatible port is 11434") {
                                StyledSettingsTextField(text: $port, placeholder: "11434")
                            }

                            SettingsToggle(
                                title: "Allow LAN access",
                                description: "Expose the server to other devices on your local network.",
                                isOn: $expose
                            )
                        }
                    }

                    if let lastError = viewModel.lastError, !lastError.isEmpty {
                        InlineErrorView(message: lastError)
                    }

                    HStack {
                        Spacer()
                        Button("Finish Setup") {
                            do {
                                try viewModel.completeOnboarding(modelsDirectory: viewModel.editableModelsDirectory, port: port, expose: expose)
                            } catch {
                                viewModel.lastError = error.localizedDescription
                            }
                        }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                    }
                }
                .padding(22)
            }
        }
    }
}

struct MenuBarContentView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    let actions: any MenuBarActionPerforming
    @State private var selectedSection: MenuBarSection = .overview
    @State private var sidebarCollapsed = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            content
        }
        .background {
            Rectangle()
                .fill(.thinMaterial)
        }
    }

    private var sidebar: some View {
        Group {
            if sidebarCollapsed {
                collapsedSidebar
            } else {
                expandedSidebar
            }
        }
    }

    private var expandedSidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            SidebarChrome(sidebarCollapsed: $sidebarCollapsed)

            SidebarBranding()

            VStack(alignment: .leading, spacing: 8) {
                ForEach(MenuBarSection.allCases) { section in
                    SidebarButton(section: section, isSelected: selectedSection == section, isCollapsed: false) {
                        selectedSection = section
                    }
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                SidebarFooterButton(title: "Reveal Config", systemImage: "doc.text.magnifyingglass", isCollapsed: false, action: viewModel.revealConfig)
                SidebarFooterButton(title: "Quit", systemImage: "xmark.circle", isCollapsed: false, action: viewModel.quit)
            }
        }
        .padding(16)
        .frame(width: 252)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                }
        }
    }

    private var collapsedSidebar: some View {
        VStack(spacing: 14) {
            SidebarChrome(sidebarCollapsed: $sidebarCollapsed)

            SidebarGlyph()

            VStack(spacing: 8) {
                ForEach(MenuBarSection.allCases) { section in
                    SidebarButton(section: section, isSelected: selectedSection == section, isCollapsed: true) {
                        selectedSection = section
                    }
                }
            }
            .padding(8)
            .background {
                GlassSurface(cornerRadius: 18)
            }

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                SidebarFooterButton(title: "Reveal Config", systemImage: "doc.text.magnifyingglass", isCollapsed: true, action: viewModel.revealConfig)
                SidebarFooterButton(title: "Quit", systemImage: "xmark.circle", isCollapsed: true, action: viewModel.quit)
            }
            .padding(8)
            .background {
                GlassSurface(cornerRadius: 18)
            }
        }
        .padding(12)
        .frame(width: 88)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(title: selectedSection.rawValue, description: selectedSection.description)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let lastError = viewModel.lastError, !lastError.isEmpty {
                        InlineErrorView(message: lastError)
                    }

                    switch selectedSection {
                    case .overview:
                        overviewContent
                    case .server:
                        serverContent
                    case .providers:
                        providersContent
                    case .mcp:
                        mcpContent
                    }
                }
                .padding(22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            OverviewHero(viewModel: viewModel, actions: actions)
        }
    }

    private var serverContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(
                title: "Server",
                icon: "network",
                description: "Keep the server settings grouped the same way Osaurus structures operational controls: network, storage, then feature flags."
            ) {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsSubsection(label: "Network") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Port", hint: "Default is 11434") {
                                StyledSettingsTextField(text: $viewModel.editablePort, placeholder: "11434")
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
            SettingsSection(
                title: "Providers",
                icon: "cloud",
                description: "Remote providers use the same tidy list-plus-editor pattern as Osaurus: existing connections first, then the add flow."
            ) {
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
            SettingsSection(
                title: "MCP",
                icon: "server.rack",
                description: "MCP server configuration mirrors the provider flow, keeping transport details tucked inside a focused editor section."
            ) {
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

private struct SidebarChrome: View {
    @Binding var sidebarCollapsed: Bool

    var body: some View {
        Group {
            if sidebarCollapsed {
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        sidebarCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.thinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                }
                .help("Expand sidebar")
            } else {
                HStack(spacing: 10) {
                    Text("NAVIGATION")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .tracking(0.7)

                    Spacer(minLength: 0)

                    Button {
                        withAnimation(.snappy(duration: 0.22)) {
                            sidebarCollapsed.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .background {
                        Circle()
                            .fill(.thinMaterial)
                            .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                    .help("Collapse sidebar")
                }
            }
        }
    }
}

private struct SidebarBranding: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SidebarGlyph()

            VStack(alignment: .leading, spacing: 4) {
                Text("LLMServerPlus")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text("Local model serving and provider routing")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background {
            GlassSurface(cornerRadius: 16)
        }
    }
}

private struct SidebarGlyph: View {
    var body: some View {
        Image(systemName: "hexagon.2.fill")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
    }
}

private struct OverviewHero: View {
    @ObservedObject var viewModel: MenuBarViewModel
    let actions: any MenuBarActionPerforming

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(viewModel.isServerAvailable ? "Server is live" : "Server is offline")
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                    Color.clear
                        .frame(height: 20)
                }

                Spacer(minLength: 0)

                Button {
                    if viewModel.isRunning {
                        actions.stopServerFromUI()
                    } else {
                        actions.startServerFromUI()
                    }
                } label: {
                    Image(systemName: viewModel.isRunning ? "stop.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(.plain)
                .background {
                    Circle()
                        .fill(Color.accentColor.gradient)
                }
                .disabled(!viewModel.canToggleServer)
                .help(viewModel.isRunning ? "Stop server" : "Start server")
            }

            HStack(spacing: 12) {
                MetricTile(
                    title: "Providers",
                    value: "\(viewModel.config.providers.count)",
                    tint: .blue,
                    status: viewModel.effectiveProviderState
                )
                MetricTile(
                    title: "MCP",
                    value: "\(viewModel.config.mcpServers.count)",
                    tint: .orange,
                    status: viewModel.effectiveMCPState
                )
                MetricTile(title: "Port", value: "\(viewModel.config.port)", tint: .green)
            }

            StaticValueField(label: "Active Endpoint", value: "http://\(viewModel.endpointText)")

            if viewModel.hasUnmanagedRunningServer {
                InlineNoticeView(message: "A server is already responding at this endpoint, but it was not launched by this menu bar session.")
            }
        }
        .padding(18)
        .background {
            GlassSurface(cornerRadius: 18, emphasis: true)
        }
    }
}

private struct MetricTile: View {
    let title: String
    let value: String
    let tint: Color
    var status: ServiceIndicatorState? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.6)

                Spacer(minLength: 0)

                if let status {
                    MetricStatusBadge(state: status)
                }
            }

            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(tint.opacity(0.18), lineWidth: 1)
                )
        }
    }
}

private struct MetricStatusBadge: View {
    let state: ServiceIndicatorState

    private var tint: Color {
        switch state {
        case .healthy:
            return .green
        case .unhealthy:
            return .red
        case .unknown:
            return .orange
        case .unavailable:
            return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)

            Text(state.label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            Capsule()
                .fill(tint.opacity(0.1))
                .overlay(
                    Capsule()
                        .stroke(tint.opacity(0.18), lineWidth: 1)
                )
        }
    }
}

private struct SidebarButton: View {
    let section: MenuBarSection
    let isSelected: Bool
    let isCollapsed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: isCollapsed ? 0 : 10) {
                Image(systemName: section.icon)
                    .font(.system(size: isCollapsed ? 15 : 13, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .frame(width: isCollapsed ? 40 : 16, height: isCollapsed ? 40 : nil)

                if !isCollapsed {
                    Text(section.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : .primary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, isCollapsed ? 0 : 12)
            .padding(.vertical, isCollapsed ? 0 : 10)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
        .help(section.rawValue)
    }
}

private struct SidebarFooterButton: View {
    let title: String
    let systemImage: String
    let isCollapsed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: isCollapsed ? 0 : 10) {
                Image(systemName: systemImage)
                    .font(.system(size: isCollapsed ? 13 : 12, weight: .medium))
                    .frame(width: isCollapsed ? 40 : 16, height: isCollapsed ? 40 : nil)
                if !isCollapsed {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: isCollapsed ? .center : .leading)
            .padding(.horizontal, isCollapsed ? 0 : 10)
            .padding(.vertical, isCollapsed ? 0 : 8)
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

private struct SettingsHeader<Trailing: View>: View {
    let title: String
    let description: String
    let trailing: Trailing

    init(
        title: String,
        description: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                if !description.isEmpty {
                    Text(description)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            trailing
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                }
        }
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    let icon: String
    let description: String?
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        icon: String,
        description: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.description = description
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
            }

            if let description {
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            content()
        }
        .padding(18)
        .background {
            GlassSurface(cornerRadius: 16)
        }
    }
}

private struct SettingsField<Content: View>: View {
    let label: String
    var hint: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content()
            if let hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct SettingsSubsection<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 4, height: 14)
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.55)
            }

            content()
                .padding(.leading, 11)
        }
    }
}

private struct DirectoryPickerField: View {
    @Binding var path: String
    @State private var showPicker = false

    var body: some View {
        HStack(spacing: 10) {
            Text(path)
                .font(.system(size: 13, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background {
                    InputSurface(cornerRadius: 12)
                }

            Button("Browse") {
                showPicker = true
            }
            .buttonStyle(SettingsButtonStyle())
        }
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                path = url.path
            }
        }
    }
}

private struct SettingsToggle: View {
    let title: String
    let description: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(12)
        .background {
            InputSurface(cornerRadius: 12)
        }
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

private struct SettingsButtonStyle: ButtonStyle {
    let isPrimary: Bool

    init(isPrimary: Bool = false) {
        self.isPrimary = isPrimary
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isPrimary ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isPrimary ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.thinMaterial))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isPrimary ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.snappy(duration: 0.16), value: configuration.isPressed)
    }
}

private struct StyledSettingsTextField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background {
                InputSurface(cornerRadius: 12)
            }
    }
}

private struct StyledSecureSettingsTextField: View {
    @Binding var text: String
    let placeholder: String
    @State private var revealText = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealText {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                } else {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .regular))

            Button {
                revealText.toggle()
            } label: {
                Image(systemName: revealText ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(revealText ? "Hide API key" : "Show API key")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background {
            InputSurface(cornerRadius: 12)
        }
    }
}

private struct ProviderCard: View {
    let title: String
    let detail: String
    let badge: String
    let onRemove: () -> Void

    init(title: String, detail: String, badge: String, onRemove: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.badge = badge
        self.onRemove = onRemove
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    TagBadge(text: badge)
                }

                Text(detail)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 12)

            Button("Remove") {
                onRemove()
            }
            .buttonStyle(SettingsButtonStyle())
        }
        .padding(13)
        .background {
            InputSurface(cornerRadius: 14)
        }
    }
}

private struct TagBadge: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .tracking(0.5)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                Capsule()
                    .fill(Color.primary.opacity(0.06))
            }
    }
}

private struct SettingsEmptyState: View {
    let title: String
    let subtitle: String
    let systemImage: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(subtitle)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background {
            InputSurface(cornerRadius: 14)
        }
    }
}

private struct StaticValueField: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.system(size: 13, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background {
                    InputSurface(cornerRadius: 12)
                }
        }
    }
}

private struct InfoLine: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 12, weight: .medium))
        }
    }
}

private struct InlineErrorView: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.orange.opacity(0.18), lineWidth: 1)
                )
        }
    }
}

private struct InlineNoticeView: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.blue.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.blue.opacity(0.16), lineWidth: 1)
                )
        }
    }
}

private struct StatusPill: View {
    let title: String
    let color: Color
    let systemImage: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            Capsule()
                .fill(color.opacity(0.1))
                .overlay(
                    Capsule()
                        .stroke(color.opacity(0.2), lineWidth: 1)
                )
        }
    }
}

private struct GlassSurface: View {
    let cornerRadius: CGFloat
    var emphasis = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(emphasis ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.thinMaterial))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(emphasis ? 0.16 : 0.1), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.08), radius: emphasis ? 16 : 10, x: 0, y: emphasis ? 8 : 4)
    }
}

private struct InputSurface: View {
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.thinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
