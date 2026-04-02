import AppKit
import SwiftUI
import LLMServerModels

public enum SettingsTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case server = "Server"
    case providers = "Providers"
    case mcp = "MCP"
    case models = "Models"
    case insights = "Insights"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .dashboard: return "rectangle.3.group.fill"
        case .server: return "gearshape.fill"
        case .providers: return "cloud.fill"
        case .mcp: return "wrench.and.screwdriver.fill"
        case .models: return "cube.fill"
        case .insights: return "chart.xyaxis.line"
        }
    }

    public var description: String {
        switch self {
        case .dashboard: return "Status overview"
        case .server: return "Network, storage, security, and feature configuration"
        case .providers: return "Remote provider connections and API credentials"
        case .mcp: return "Connected MCP servers and bridge routing"
        case .models: return "Local MLX models in your models directory"
        case .insights: return "All API request history, searchable and filterable"
        }
    }
}

fileprivate enum InsightsSubTab: String, CaseIterable {
    case summary = "Summary"
    case logs = "Logs"
}

public struct SettingsView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var selectedTab: SettingsTab = .dashboard
    @State private var sidebarCollapsed = false
    @State private var modelSearchText = ""
    @State private var collapsedLocalProviders: Set<String> = []
    @State private var collapsedRemoteProviders: Set<String> = []
    @State private var insightsSubTab: InsightsSubTab = .summary
    @State private var logSearchText = ""
    @State private var showProviderSheet = false
    @State private var editingProvider: RemoteProviderConfig? = nil
    @State private var showMCPSheet = false
    @State private var editingMCPServer: MCPServerConfig? = nil
    @State private var showQuitMenubarConfirm = false
    @State private var showQuitAllConfirm = false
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
        .frame(minWidth: 900, minHeight: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: selectedTab) { _, newTab in
            viewModel.lastError = nil
            switch newTab {
            case .dashboard, .providers, .insights:
                viewModel.startDiagnosticsPolling()
            case .mcp:
                viewModel.stopDiagnosticsPolling()
                Task { await viewModel.refreshMCPDiagnostics() }
            default:
                viewModel.stopDiagnosticsPolling()
            }
        }
        .onAppear {
            switch selectedTab {
            case .dashboard, .providers, .insights:
                viewModel.startDiagnosticsPolling()
            case .mcp:
                Task { await viewModel.refreshMCPDiagnostics() }
            default:
                break
            }
        }
        .onDisappear { viewModel.stopDiagnosticsPolling() }
        .sheet(isPresented: $viewModel.showingAbout) {
            AboutView(viewModel: viewModel)
        }
        .alert("Quit Menubar App?", isPresented: $showQuitMenubarConfirm) {
            Button("Quit Menubar", role: .destructive) { viewModel.quitMenuBar() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server will keep running. You can restart the menubar app at any time.")
        }
        .alert("Stop Server & Quit?", isPresented: $showQuitAllConfirm) {
            Button("Stop Server & Quit", role: .destructive) { viewModel.quitAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will stop the server and quit the menubar app. Any in-progress requests will be interrupted.")
        }
    }

    private var sidebar: some View {
        VStack(alignment: sidebarCollapsed ? .center : .leading, spacing: 0) {
            collapseToggle
            if !sidebarCollapsed { branding }
            itemList
            Spacer(minLength: 0)
            sidebarBottomButtons
        }
        .padding(.top, 26)
        .padding(.bottom, 16)
        .padding(.horizontal, sidebarCollapsed ? 8 : 12)
        .frame(width: sidebarCollapsed ? 64 : 220)
        .background(Color(nsColor: .windowBackgroundColor))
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
            Image(systemName: "server.rack")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 1)
                        )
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
                        if tab == .insights { Task { await viewModel.fetchLog() } }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var sidebarBottomButtons: some View {
        VStack(spacing: 2) {
            SidebarActionButton(
                icon: "info.circle",
                label: "About",
                isCollapsed: sidebarCollapsed
            ) {
                viewModel.showingAbout = true
            }
            SidebarActionButton(
                icon: "rectangle.portrait.and.arrow.right",
                label: "Quit Menubar",
                isCollapsed: sidebarCollapsed
            ) {
                showQuitMenubarConfirm = true
            }
            SidebarActionButton(
                icon: "power",
                label: "Quit All",
                isCollapsed: sidebarCollapsed
            ) {
                showQuitAllConfirm = true
            }
        }
        .padding(.top, 8)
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

            switch selectedTab {
            case .dashboard:
                dashboardScrollContent
            case .insights:
                insightsContent
            case .models:
                modelsScrollContent
            default:
                regularScrollContent
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var dashboardScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lastError = viewModel.lastError, !lastError.isEmpty {
                    InlineErrorView(message: lastError)
                        .padding(.bottom, 16)
                }
                dashboardContent
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .refreshable {
            await viewModel.refreshDiagnostics()
            viewModel.scanModels()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var regularScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lastError = viewModel.lastError, !lastError.isEmpty {
                    InlineErrorView(message: lastError)
                        .padding(.bottom, 16)
                }
                switch selectedTab {
                case .server: serverContent
                case .providers: providersContent
                case .mcp: mcpContent
                default: EmptyView()
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var modelsScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lastError = viewModel.lastError, !lastError.isEmpty {
                    InlineErrorView(message: lastError)
                        .padding(.bottom, 16)
                }
                modelsContent
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .refreshable { viewModel.scanModels() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Dashboard Tab

    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            DashboardServerStatusCard(viewModel: viewModel)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                DashboardStatCard(
                    icon: "cloud.fill", iconColor: .purple,
                    count: viewModel.config.providers.count, label: "Providers",
                    healthState: viewModel.config.providers.isEmpty ? nil : viewModel.effectiveProviderState,
                    onTap: viewModel.config.providers.isEmpty ? nil : { withAnimation(.easeOut(duration: 0.2)) { selectedTab = .providers } }
                )
                DashboardStatCard(
                    icon: "wrench.and.screwdriver.fill", iconColor: .orange,
                    count: viewModel.config.mcpServers.count, label: "MCP Servers",
                    healthState: viewModel.config.mcpServers.isEmpty ? nil : viewModel.effectiveMCPState,
                    onTap: viewModel.config.mcpServers.isEmpty ? nil : { withAnimation(.easeOut(duration: 0.2)) { selectedTab = .mcp } }
                )
                DashboardStatCard(icon: "cube.fill", iconColor: .blue, count: viewModel.discoveredLocalModels.count, label: "Local Models")
                DashboardStatCard(icon: "globe", iconColor: .teal, count: viewModel.discoveredRemoteModels.count, label: "Remote Models")
            }

            if viewModel.isServerAvailable {
                VStack(alignment: .leading, spacing: 10) {
                    Text("QUICK ACTIONS")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .tracking(0.55)
                    HStack(spacing: 10) {
                        Button { viewModel.stopServer() } label: {
                            Label("Stop Server", systemImage: "stop.fill")
                        }
                        .buttonStyle(DashboardActionButtonStyle(color: .red))

                        Spacer()
                    }
                }
            }
        }
        .onAppear { viewModel.scanModels() }
    }

    // MARK: - Server Tab

    private var serverContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSection(title: "Network", icon: "network") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(label: "Listen Host", hint: "127.0.0.1 for local only, 0.0.0.0 for LAN") {
                            StyledSettingsTextField(text: $viewModel.editableListenHost, placeholder: "127.0.0.1")
                        }
                        .frame(maxWidth: .infinity)
                        SettingsField(label: "Port") {
                            StyledSettingsTextField(text: $viewModel.editablePort, placeholder: "5801")
                        }
                        .frame(width: 80)
                    }
                }
            }

            SettingsSection(title: "Storage", icon: "internaldrive.fill") {
                SettingsField(label: "Models Directory", hint: "Folder that contains local MLX model directories") {
                    DirectoryPickerField(path: $viewModel.editableModelsDirectory)
                }
            }

            SettingsSection(title: "Security", icon: "lock.fill") {
                SettingsField(label: "Auth Token", hint: "Require Bearer token on all requests. Leave empty to disable.") {
                    StyledSecureSettingsTextField(text: $viewModel.editableAuthToken, placeholder: "Optional secret token")
                }
            }

            HStack(alignment: .top, spacing: 16) {
                SettingsSection(title: "Logging", icon: "doc.text.fill") {
                    SettingsField(label: "Log Level") {
                        Picker("Log Level", selection: $viewModel.editableLogLevel) {
                            ForEach(LogLevel.allCases, id: \.self) { level in
                                Text(level.rawValue.capitalized).tag(level)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                .frame(maxWidth: .infinity)

                SettingsSection(title: "Features", icon: "puzzlepiece.fill") {
                    SettingsToggle(
                        title: "Enable MCP bridge",
                        description: "Expose configured MCP tools through the server endpoints.",
                        isOn: $viewModel.editableMCPEnabled
                    )
                }
                .frame(maxWidth: .infinity)
            }

            SettingsSection(title: "Inference", icon: "cpu.fill") {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsField(label: "Concurrent inference slots", hint: "Number of requests that can run in parallel (1–8).") {
                        Stepper(
                            value: $viewModel.editableMaxConcurrentInferenceSlots,
                            in: 1...8
                        ) {
                            Text("\(viewModel.editableMaxConcurrentInferenceSlots)")
                                .monospacedDigit()
                        }
                    }
                    SettingsField(label: "Inference queue depth", hint: "Maximum requests queued while all slots are busy (0 = unlimited).") {
                        Stepper(
                            value: $viewModel.editableMaxInferenceQueueDepth,
                            in: 0...256
                        ) {
                            Text("\(viewModel.editableMaxInferenceQueueDepth)")
                                .monospacedDigit()
                        }
                    }
                    TagBadge(text: "Requires restart")
                }
            }

            HStack(spacing: 10) {
                Button("Save Settings") {
                    Task {
                        do {
                            try await viewModel.saveSettings()
                        } catch {
                            viewModel.lastError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(SettingsButtonStyle(isPrimary: true))

                Button("Open Config in Finder") {
                    viewModel.openConfigInFinder()
                }
                .buttonStyle(SettingsButtonStyle())

                Spacer()

                Button("Reset to Defaults") {
                    do {
                        try viewModel.resetToDefaults()
                    } catch {
                        viewModel.lastError = error.localizedDescription
                    }
                }
                .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    // MARK: - Providers Tab

    private var providersContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSubsection(label: "Configured") {
                VStack(alignment: .leading, spacing: 0) {
                    if viewModel.config.providers.isEmpty {
                        SettingsEmptyState(
                            title: "No providers configured",
                            subtitle: "Add a remote OpenAI-compatible or Anthropic-compatible provider.",
                            systemImage: "cloud.slash"
                        )
                    } else {
                        ForEach(viewModel.config.providers, id: \.name) { provider in
                            let health = viewModel.providerDiagnostics.first(where: { $0.name == provider.name })?.state
                            ProviderCard(
                                title: provider.name,
                                detail: provider.baseURL,
                                badge: "Remote",
                                icon: "cloud.fill",
                                healthState: health,
                                isEnabled: provider.enabled,
                                onEdit: {
                                    editingProvider = provider
                                    showProviderSheet = true
                                }
                            ) {
                                Task { try? await viewModel.removeProvider(name: provider.name) }
                            }
                        }
                    }
                    HStack {
                        Button {
                            editingProvider = nil
                            showProviderSheet = true
                        } label: {
                            Label("Add Provider", systemImage: "plus")
                        }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                        Spacer()
                    }
                    .padding(.top, 10)
                }
            }
        }
        .sheet(isPresented: $showProviderSheet) {
            ProviderFormSheet(editing: editingProvider) { name, baseURL, apiKey, env, enabled in
                try await viewModel.upsertProvider(
                    editingName: editingProvider?.name,
                    name: name,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    env: env,
                    enabled: enabled
                )
            }
        }
    }

    // MARK: - MCP Tab

    private var mcpContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSubsection(label: "Configured") {
                VStack(alignment: .leading, spacing: 0) {
                    if viewModel.config.mcpServers.isEmpty {
                        SettingsEmptyState(
                            title: "No MCP servers configured",
                            subtitle: "Add stdio or HTTP MCP servers to expose more tools.",
                            systemImage: "wrench.and.screwdriver"
                        )
                    } else {
                        ForEach(viewModel.config.mcpServers) { server in
                            MCPServerCard(
                                server: server,
                                diagnostic: viewModel.mcpDiagnostics.first(where: { $0.name == server.name }),
                                onEdit: {
                                    editingMCPServer = server
                                    showMCPSheet = true
                                }
                            ) {
                                Task { try? await viewModel.removeMCPServer(name: server.name) }
                            }
                        }
                    }
                    HStack {
                        Button {
                            editingMCPServer = nil
                            showMCPSheet = true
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
        .sheet(isPresented: $showMCPSheet) {
            MCPServerFormSheet(editing: editingMCPServer) { name, transport, command, url, toolPrefix, environment, headers, enabled in
                try await viewModel.upsertMCPServer(
                    editingName: editingMCPServer?.name,
                    name: name,
                    transport: transport,
                    command: command,
                    url: url,
                    toolPrefix: toolPrefix,
                    environment: environment,
                    headers: headers,
                    enabled: enabled
                )
            }
        }
    }

    // MARK: - Models Tab

    private var filteredLocalModels: [LocalModelInfo] {
        guard !modelSearchText.isEmpty else { return viewModel.discoveredLocalModels }
        return viewModel.discoveredLocalModels.filter { $0.name.localizedCaseInsensitiveContains(modelSearchText) }
    }

    private var filteredRemoteModels: [LocalModelInfo] {
        guard !modelSearchText.isEmpty else { return viewModel.discoveredRemoteModels }
        return viewModel.discoveredRemoteModels.filter { $0.name.localizedCaseInsensitiveContains(modelSearchText) }
    }

    private func providerGroups(from models: [LocalModelInfo]) -> [(provider: String, models: [LocalModelInfo])] {
        var groups: [String: [LocalModelInfo]] = [:]
        var order: [String] = []
        for model in models {
            let p = model.provider
            if groups[p] == nil { order.append(p) }
            groups[p, default: []].append(model)
        }
        return order.map { ($0, groups[$0]!) }
    }

    private func expandedBinding(provider: String, collapsed: Binding<Set<String>>) -> Binding<Bool> {
        Binding(
            get: { !collapsed.wrappedValue.contains(provider) || !modelSearchText.isEmpty },
            set: { if $0 { collapsed.wrappedValue.remove(provider) } else { collapsed.wrappedValue.insert(provider) } }
        )
    }

    private var modelsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Search models...", text: $modelSearchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))

            if viewModel.discoveredLocalModels.isEmpty && viewModel.discoveredRemoteModels.isEmpty {
                SettingsEmptyState(
                    title: "No models found",
                    subtitle: "Place MLX model directories (containing config.json) in your models directory.",
                    systemImage: "cube.transparent"
                )
            } else {
                let localGroups = providerGroups(from: filteredLocalModels)
                let remoteGroups = providerGroups(from: filteredRemoteModels)

                if !viewModel.discoveredLocalModels.isEmpty {
                    SettingsSubsection(label: "Local (\(viewModel.discoveredLocalModels.count))") {
                        VStack(spacing: 0) {
                            if localGroups.isEmpty {
                                Text("No results")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(localGroups, id: \.provider) { group in
                                    ProviderGroupSection(
                                        provider: group.provider,
                                        models: group.models,
                                        isExpanded: expandedBinding(provider: group.provider, collapsed: $collapsedLocalProviders)
                                    )
                                }
                            }
                        }
                    }
                }

                if !remoteGroups.isEmpty {
                    if !viewModel.discoveredLocalModels.isEmpty { SettingsDivider() }
                    SettingsSubsection(label: "Remote (\(viewModel.discoveredRemoteModels.count))") {
                        VStack(spacing: 0) {
                            ForEach(remoteGroups, id: \.provider) { group in
                                ProviderGroupSection(
                                    provider: group.provider,
                                    models: group.models,
                                    isExpanded: expandedBinding(provider: group.provider, collapsed: $collapsedRemoteProviders)
                                )
                            }
                        }
                    }
                }
            }
        }
        .onAppear { viewModel.scanModels() }
    }

    // MARK: - Insights Tab

    private var inferenceEntries: [RequestLogEntry] {
        viewModel.requestLog.filter { $0.model != nil }
    }

    private var filteredLogEntries: [RequestLogEntry] {
        guard !logSearchText.isEmpty else { return viewModel.requestLog }
        return viewModel.requestLog.filter { entry in
            entry.method.localizedCaseInsensitiveContains(logSearchText) ||
            entry.path.localizedCaseInsensitiveContains(logSearchText) ||
            String(entry.statusCode).contains(logSearchText) ||
            (entry.model?.localizedCaseInsensitiveContains(logSearchText) ?? false)
        }
    }

    private var insightsContent: some View {
        VStack(spacing: 0) {
            insightsSubTabPicker
            Divider()
            switch insightsSubTab {
            case .summary: insightsSummaryContent
            case .logs:    insightsLogsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await viewModel.fetchLog()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await viewModel.fetchLog()
            }
        }
    }

    private var insightsSubTabPicker: some View {
        HStack {
            Spacer()
            Picker("", selection: $insightsSubTab) {
                ForEach(InsightsSubTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 200)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var insightsSummaryContent: some View {
        let stats = InsightsStats(entries: inferenceEntries)
        return List {
            insightsStatsGrid(stats: stats)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            insightsTableHeader
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.primary.opacity(0.03))

            Divider().opacity(0.5)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if inferenceEntries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No inference requests yet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Make a /v1/chat/completions or /v1/messages request to see data here.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(inferenceEntries) { entry in
                    InsightsTableRow(entry: entry)
                        .listRowSeparator(.visible)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await viewModel.fetchLog() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                insightsBottomBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func insightsStatsGrid(stats: InsightsStats) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            InsightStatCard(
                label: "Requests",
                value: "\(stats.totalRequests)",
                secondary: "\(stats.successCount) successful"
            )
            InsightStatCard(
                label: "Tokens Generated",
                value: InsightsStats.formatTokenCount(stats.totalCompletionTokens),
                secondary: "\(InsightsStats.formatTokenCount(stats.totalPromptTokens)) prompt"
            )
            InsightStatCard(
                label: "Avg Speed",
                value: stats.avgTokensPerSecond.map { String(format: "%.1f tok/s", $0) } ?? "—",
                secondary: stats.speedSampleCount == 0 ? "no data" : "\(stats.speedSampleCount) samples"
            )
            InsightStatCard(
                label: "Top Model",
                value: stats.topModel?.components(separatedBy: "/").last ?? "—",
                secondary: stats.topModel != nil ? "\(stats.topModelCount) requests" : "no data"
            )
            InsightStatCard(
                label: "Success Rate",
                value: stats.successRate.map { String(format: "%.1f%%", $0) } ?? "—",
                secondary: stats.totalRequests > 0 ? "\(stats.totalRequests - stats.successCount) errors" : "no data"
            )
            InsightStatCard(
                label: "Tracking Since",
                value: stats.trackingSince.map { Self.insightsDateFormatter.string(from: $0) } ?? "—",
                secondary: stats.trackingSince == nil ? "no data" : "\(stats.totalRequests) total"
            )
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private static let insightsDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    private var insightsTableHeader: some View {
        HStack(spacing: 0) {
            Text("Date").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading).padding(.leading, 16)
            Text("Model").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Prompt").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            Text("Completion").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)
            Text("Speed").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
            Text("Status").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing).padding(.trailing, 16)
        }
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    private var insightsBottomBar: some View {
        HStack {
            Text("\(inferenceEntries.count) record\(inferenceEntries.count == 1 ? "" : "s")")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Clear History") {
                Task { await viewModel.clearLog() }
            }
            .buttonStyle(DashboardActionButtonStyle(color: .red))
            .disabled(viewModel.requestLog.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var insightsLogsContent: some View {
        VStack(spacing: 0) {
            TextField("Search logs...", text: $logSearchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 8)

            List {
                if filteredLogEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: logSearchText.isEmpty ? "list.bullet.clock" : "magnifyingglass")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(logSearchText.isEmpty ? "No requests logged" : "No results")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(logSearchText.isEmpty ? "All server requests appear here after they are handled." : "Try a different search term.")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredLogEntries) { entry in
                        LogEntryRow(entry: entry)
                            .listRowSeparator(.visible)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await viewModel.fetchLog() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
         .frame(maxWidth: .infinity, maxHeight: .infinity)
         .onAppear { Task { await viewModel.fetchLog() } }
     }
 }

 // MARK: - Sidebar Action Button

private struct SidebarActionButton: View {
    let icon: String
    let label: String
    let isCollapsed: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            if isCollapsed {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isHovering ? Color.primary.opacity(0.05) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                    .help(label)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(label)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isHovering ? Color.primary.opacity(0.05) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
    }
}

// MARK: - Sidebar Item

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

// MARK: - MCP Server Card (Settings tab)

private struct MCPServerCard: View {
    let server: MCPServerConfig
    let diagnostic: MCPServerDiagnostic?
    var onEdit: (() -> Void)? = nil
    let onRemove: () -> Void
    @State private var expanded = false

    private var healthState: ServiceIndicatorState? {
        guard let d = diagnostic else { return nil }
        return d.connected ? .healthy : .unhealthy
    }

    private var tools: [MCPToolDescriptor] { diagnostic?.tools ?? [] }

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
                    let detail = server.transport == .stdio ? (server.command ?? "") : (server.url ?? "")
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                if !tools.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(tools.count)")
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
                    .buttonStyle(.plain)
                    .help("\(tools.count) tools")
                }
                if let onEdit {
                    Button { onEdit() } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Edit")
                }
                Button { onRemove() } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
            .padding(.vertical, 9)

            if expanded && !tools.isEmpty {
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

// MARK: - Provider Group Section

private struct ProviderGroupSection: View {
    let provider: String
    let models: [LocalModelInfo]
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.18), value: isExpanded)
                        .frame(width: 20, alignment: .center)
                    Text(provider)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(models.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
                .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            Divider()
                .opacity(0.4)
                .padding(.leading, 30)

            if isExpanded {
                ForEach(models) { model in
                    ModelRow(model: model, displayName: model.shortName)
                        .padding(.leading, 22)
                }
            }
        }
    }
}

// MARK: - Model Row

private struct ModelRow: View {
    let model: LocalModelInfo
    var displayName: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "cube")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, alignment: .center)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName ?? model.name)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                    if !model.path.isEmpty {
                        Text(model.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                if !model.formattedSize.isEmpty {
                    Text(model.formattedSize)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 9)
            Divider()
                .opacity(0.4)
                .padding(.leading, 30)
        }
    }
}

// MARK: - Log Entry Row

private struct LogEntryRow: View {
    let entry: RequestLogEntry

    private var statusColor: Color {
        switch entry.statusCode {
        case 200..<300: return .green
        case 400..<500: return .orange
        case 500...: return .red
        default: return .secondary
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        HStack(spacing: 10) {
            Text(String(entry.statusCode))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(statusColor)
                .frame(width: 36, alignment: .trailing)

            Text(entry.method)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)

            Text(entry.path)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Text(String(format: "%.0f ms", entry.durationMs))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Text(Self.timeFormatter.string(from: entry.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - Insights Views

private struct InsightStatCard: View {
    let label: String
    let value: String
    let secondary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(secondary)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background { InputSurface(cornerRadius: 12) }
    }
}

private struct InsightsTableRow: View {
    let entry: RequestLogEntry

    private var statusColor: Color {
        switch entry.statusCode {
        case 200..<300: return .green
        case 400..<500: return .orange
        case 500...: return .red
        default: return .secondary
        }
    }

    private static let rowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm:ss"
        return f
    }()

    var body: some View {
        HStack(spacing: 0) {
            Text(Self.rowDateFormatter.string(from: entry.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
                .padding(.leading, 16)

            Text(entry.model?.components(separatedBy: "/").last ?? "—")
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(entry.promptTokens.map { "\($0)" } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)

            Text(entry.completionTokens.map { "\($0)" } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)

            Text(entry.tokensPerSecond.map { String(format: "%.1f", $0) } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)

            Text(String(entry.statusCode))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(statusColor)
                .frame(width: 60, alignment: .trailing)
                .padding(.trailing, 16)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

// MARK: - Dashboard Cards

private struct DashboardServerStatusCard: View {
    @ObservedObject var viewModel: MenuBarViewModel

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SERVER STATUS")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.tertiary)
                .tracking(0.55)

            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LLMServerPlus")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(viewModel.isServerAvailable ? "Running" : "Stopped")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(viewModel.isServerAvailable ? Color.green : .secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    if let date = viewModel.lastDiagnosticsRefreshDate {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Text("Last checked \(Self.timeFormatter.string(from: date))")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        Image(systemName: "network")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Text("http://\(viewModel.endpointText)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("http://\(viewModel.endpointText)", forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Copy server URL")
                    }
                }
            }
        }
        .padding(18)
        .background { InputSurface(cornerRadius: 16) }
    }
}

private struct DashboardStatCard: View {
    let icon: String
    let iconColor: Color
    let count: Int
    let label: String
    var healthState: ServiceIndicatorState? = nil
    var onTap: (() -> Void)? = nil
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text("\(count)")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
            }
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if onTap != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background {
            InputSurface(cornerRadius: 14)
            if hovered && onTap != nil {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
        }
        .overlay(alignment: .topTrailing) {
            if let state = healthState {
                ServiceDot(state: state)
                    .padding(10)
            }
        }
        .onHover { hovered = onTap != nil ? $0 : false }
        .onTapGesture { onTap?() }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

private struct DashboardActionButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.1))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(color.opacity(0.2), lineWidth: 1)
                    )
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.16), value: configuration.isPressed)
    }
}
