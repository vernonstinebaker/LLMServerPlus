import AppKit
import LLMServerModels
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard"
    case server = "Server"
    case providers = "Providers"
    case mcp = "MCP"
    case models = "Models"
    case insights = "Insights"

    public var id: String {
        rawValue
    }

    public var icon: String {
        switch self {
        case .dashboard: "rectangle.3.group.fill"
        case .server: "gearshape.fill"
        case .providers: "cloud.fill"
        case .mcp: "wrench.and.screwdriver.fill"
        case .models: "cube.fill"
        case .insights: "chart.xyaxis.line"
        }
    }

    public var description: String {
        switch self {
        case .dashboard: "Status overview"
        case .server: "Network, storage, security, and feature configuration"
        case .providers: "Remote provider connections and API credentials"
        case .mcp: "Connected MCP servers and bridge routing"
        case .models: "Local MLX models in your models directory"
        case .insights: "All API request history, searchable and filterable"
        }
    }
}

private enum InsightsSubTab: String, CaseIterable {
    case summary = "Summary"
    case logs = "Logs"
}

public struct SettingsView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var selectedTab: SettingsTab = .dashboard
    @State private var sidebarCollapsed = false
    @State private var modelSearchText = ""
    // periphery:ignore
    @State private var collapsedLocalProviders: Set<String> = []
    // periphery:ignore
    @State private var collapsedRemoteProviders: Set<String> = []
    // periphery:ignore
    @State private var localModelsCollapsed = false
    // periphery:ignore
    @State private var remoteModelsCollapsed = false
    @State private var insightsSubTab: InsightsSubTab = .summary
    @State private var insightsSummarySearchText: String = ""
    @State private var insightsLogsSearchText: String = ""
    @State private var insightsSortColumn: InsightsSortColumn = .date
    @State private var insightsSortAscending: Bool = false
    @State private var showProviderSheet = false
    @State private var editingProvider: RemoteProviderConfig?
    @State private var editingMCPServer: MCPServerConfig?
    @State private var showQuitMenubarConfirm = false
    @State private var showQuitAllConfirm = false
    @State private var showUnloadModelsConfirm = false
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
            viewModel.configureDiagnostics(for: newTab)
            if newTab == .mcp {
                Task { await viewModel.refreshMCPDiagnostics(forceConnect: true) }
            } else if newTab == .models {
                viewModel.scanModels()
                Task { await viewModel.refreshModelsDiagnostics() }
            }
        }
        .onAppear {
            viewModel.configureDiagnostics(for: selectedTab)
            switch selectedTab {
            case .dashboard, .providers, .insights:
                Task {
                    await viewModel.refreshDiagnostics(includeModels: false)
                    if viewModel.config.mcpServers.contains(where: \.enabled) {
                        await viewModel.refreshMCPDiagnostics()
                    }
                }
            case .models:
                Task {
                    viewModel.scanModels()
                    await viewModel.refreshModelsDiagnostics()
                }
            case .mcp:
                Task { await viewModel.refreshMCPDiagnostics(forceConnect: true) }
            default:
                break
            }
        }
        .onDisappear {
            viewModel.setSettingsPolling(false)
            viewModel.setInsightsPolling(false)
        }
        .sheet(isPresented: $viewModel.showingAbout) {
            AboutView(viewModel: viewModel)
        }
        .alert("Unload Cached Models?", isPresented: $showUnloadModelsConfirm) {
            Button("Unload", role: .destructive) {
                Task { await viewModel.unloadCachedModels() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears all locally cached MLX models from memory. The next request will reload models from disk.")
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
            if !sidebarCollapsed {
                branding
            }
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
                        if tab == .insights {
                            Task { await viewModel.fetchLog() }
                        }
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
            case .providers:
                providersPageContent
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
            if viewModel.config.mcpServers.contains(where: \.enabled) {
                await viewModel.refreshMCPDiagnostics()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var providersPageContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let lastError = viewModel.lastError, !lastError.isEmpty {
                InlineErrorView(message: lastError)
                    .padding(.bottom, 16)
            }
            providersContent
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .refreshable {
            await viewModel.refreshProviderDiagnostics()
        }
    }

    private var regularScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lastError = viewModel.lastError, !lastError.isEmpty {
                    InlineErrorView(message: lastError)
                        .padding(.bottom, 16)
                }
                switch selectedTab {
                case .server: serverContent
                case .mcp: mcpContent
                default: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .refreshable {
            switch selectedTab {
            case .mcp:
                await viewModel.refreshMCPDiagnostics(forceConnect: true)
            default:
                break
            }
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
        .refreshable {
            viewModel.scanModels()
            await viewModel.refreshModelsDiagnostics()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            DashboardServerStatusCard(viewModel: viewModel)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                DashboardStatCard(
                    icon: "cloud.fill", iconColor: .purple,
                    count: viewModel.config.providers.count, label: "Providers",
                    healthState: viewModel.config.providers.isEmpty ? nil : viewModel.effectiveProviderState,
                    onTap: viewModel.config.providers
                        .isEmpty ? nil : { withAnimation(.easeOut(duration: 0.2)) { selectedTab = .providers } }
                )
                DashboardStatCard(
                    icon: "wrench.and.screwdriver.fill", iconColor: .orange,
                    count: viewModel.config.mcpServers.count, label: "MCP Servers",
                    healthState: viewModel.config.mcpServers.isEmpty ? nil : viewModel.effectiveMCPState,
                    onTap: viewModel.config.mcpServers
                        .isEmpty ? nil : { withAnimation(.easeOut(duration: 0.2)) { selectedTab = .mcp } }
                )
                DashboardStatCard(
                    icon: "cube.fill",
                    iconColor: .blue,
                    count: viewModel.localModelCount,
                    label: "Local Models"
                )
                DashboardStatCard(
                    icon: "globe",
                    iconColor: .teal,
                    count: viewModel.remoteModelCount,
                    label: "Remote Models"
                )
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

                        Button { showUnloadModelsConfirm = true } label: {
                            Label("Unload Cached Models", systemImage: "memorychip")
                        }
                        .buttonStyle(DashboardActionButtonStyle(color: .orange))
                        .disabled(!viewModel.canUnloadCachedModels)

                        Spacer()
                    }
                }
            }
        }
    }

    private var portStringBinding: Binding<String> {
        Binding(
            get: { String(viewModel.editableConfig.port) },
            set: { viewModel.editableConfig.port = Int($0) ?? viewModel.editableConfig.port }
        )
    }

    private var authTokenBinding: Binding<String> {
        Binding(
            get: { viewModel.editableConfig.authToken ?? "" },
            set: { viewModel.editableConfig.authToken = $0.isEmpty ? nil : $0 }
        )
    }

    private var localTopPBinding: Binding<String> {
        optionalFloatBinding(
            get: { viewModel.editableConfig.localTopP },
            set: { viewModel.editableConfig.localTopP = $0 }
        )
    }

    private var localKVBitsBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localKVBits },
            set: { viewModel.editableConfig.localKVBits = $0 }
        )
    }

    private var localKVGroupSizeBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localKVGroupSize },
            set: { viewModel.editableConfig.localKVGroupSize = $0 }
        )
    }

    private var localQuantizedKVStartBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localQuantizedKVStart },
            set: { viewModel.editableConfig.localQuantizedKVStart = $0 }
        )
    }

    private var localMaxKVSizeBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localMaxKVSize },
            set: { viewModel.editableConfig.localMaxKVSize = $0 }
        )
    }

    private var localPrefillStepSizeBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localPrefillStepSize },
            set: { viewModel.editableConfig.localPrefillStepSize = $0 }
        )
    }

    private var maxPromptTokensBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.maxPromptTokens },
            set: { viewModel.editableConfig.maxPromptTokens = $0 }
        )
    }

    private var maxQueueWaitMsBinding: Binding<String> {
        optionalDoubleBinding(
            get: { viewModel.editableConfig.maxQueueWaitMs },
            set: { viewModel.editableConfig.maxQueueWaitMs = $0 }
        )
    }

    private var localWiredLimitMBBinding: Binding<String> {
        optionalIntBinding(
            get: { viewModel.editableConfig.localWiredLimitMB },
            set: { viewModel.editableConfig.localWiredLimitMB = $0 }
        )
    }

    private var diskCacheDirectoryBinding: Binding<String> {
        Binding(
            get: { viewModel.editableConfig.diskCacheDirectory ?? "" },
            set: { viewModel.editableConfig.diskCacheDirectory = $0.isEmpty ? nil : $0 }
        )
    }

    private var diskCacheMaxGBBinding: Binding<String> {
        Binding(
            get: {
                let value = viewModel.editableConfig.diskCacheMaxGB
                return value.truncatingRemainder(dividingBy: 1) == 0
                    ? String(Int(value))
                    : String(value)
            },
            set: {
                if let parsed = Float($0) {
                    viewModel.editableConfig.diskCacheMaxGB = max(0.1, parsed)
                }
            }
        )
    }

    private var draftModelPathsBinding: Binding<String> {
        Binding(
            get: {
                viewModel.editableConfig.draftModelPaths
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key) = \($0.value)" }
                    .joined(separator: "\n")
            },
            set: { value in
                var paths: [String: String] = [:]
                for line in value.split(whereSeparator: \.isNewline) {
                    let parts = line.split(separator: "=", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }
                    guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
                    paths[parts[0]] = parts[1]
                }
                viewModel.editableConfig.draftModelPaths = paths
            }
        )
    }

    private func optionalIntBinding(get: @escaping () -> Int?, set: @escaping (Int?) -> Void) -> Binding<String> {
        Binding(
            get: { get().map(String.init) ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                set(trimmed.isEmpty ? nil : Int(trimmed))
            }
        )
    }

    private func optionalDoubleBinding(
        get: @escaping () -> Double?,
        set: @escaping (Double?) -> Void
    ) -> Binding<String> {
        Binding(
            get: { get().map { (value: Double) -> String in String(value) } ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                set(trimmed.isEmpty ? nil : Double(trimmed))
            }
        )
    }

    private func optionalFloatBinding(get: @escaping () -> Float?, set: @escaping (Float?) -> Void) -> Binding<String> {
        Binding(
            get: { get().map { String($0) } ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                set(trimmed.isEmpty ? nil : Float(trimmed))
            }
        )
    }

    private var serverContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsSection(title: "Network", icon: "network") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(label: "Listen Host", hint: "127.0.0.1 for local only, 0.0.0.0 for LAN") {
                            StyledSettingsTextField(
                                text: $viewModel.editableConfig.listenHost,
                                placeholder: "127.0.0.1"
                            )
                        }
                        .frame(maxWidth: .infinity)
                        SettingsField(label: "Port") {
                            StyledSettingsTextField(text: portStringBinding, placeholder: "5801")
                        }
                        .frame(width: 80)
                    }
                }
            }

            SettingsSection(title: "Storage", icon: "internaldrive.fill") {
                SettingsField(label: "Models Directory", hint: "Folder that contains local MLX model directories") {
                    DirectoryPickerField(path: $viewModel.editableConfig.modelsDirectory)
                }
            }

            SettingsSection(title: "Security", icon: "lock.fill") {
                SettingsField(
                    label: "Auth Token",
                    hint: "Require Bearer token on all requests. Leave empty to disable."
                ) {
                    StyledSecureSettingsTextField(text: authTokenBinding, placeholder: "Optional secret token")
                }
            }

            HStack(alignment: .top, spacing: 16) {
                SettingsSection(title: "Logging", icon: "doc.text.fill") {
                    SettingsField(label: "Log Level") {
                        Picker("Log Level", selection: $viewModel.editableConfig.logLevel) {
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
                        isOn: $viewModel.editableConfig.mcpEnabled
                    )
                }
                .frame(maxWidth: .infinity)
            }

            SettingsSection(title: "Inference", icon: "cpu.fill") {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsField(
                        label: "Runtime profile",
                        hint: "Choose a profile for common local inference priorities; explicit numeric overrides below still win."
                    ) {
                        Picker("Runtime profile", selection: $viewModel.editableConfig.runtimeProfile) {
                            ForEach(RuntimeProfile.allCases, id: \.self) { profile in
                                Text(profile.displayName).tag(profile)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    SettingsField(
                        label: "Speculative decoding",
                        hint: "Off is the safe default. Auto prefers in-checkpoint MTP when the checkpoint keeps MTP heads, otherwise a validated DFlash drafter."
                    ) {
                        Picker(
                            "Speculative decoding",
                            selection: $viewModel.editableConfig.speculativeDecodingProfile
                        ) {
                            ForEach(SpeculativeDecodingProfile.allCases, id: \.self) { profile in
                                Text(profile.displayName).tag(profile)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    SettingsField(
                        label: "Speculative block size",
                        hint: "Tokens drafted per verify round (1–16). Request block_size overrides this."
                    ) {
                        Stepper(
                            value: $viewModel.editableConfig.speculativeBlockSize,
                            in: SpeculativeDecodingLimits.minBlockSize ... SpeculativeDecodingLimits.maxBlockSize
                        ) {
                            Text("\(viewModel.editableConfig.speculativeBlockSize)")
                                .monospacedDigit()
                        }
                    }
                    SettingsField(
                        label: "Draft model paths",
                        hint: "One target-model = drafter-path mapping per line. Paths must remain inside the models directory."
                    ) {
                        TextEditor(text: draftModelPathsBinding)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 72)
                    }
                    SettingsDivider()
                    SettingsField(
                        label: "Concurrent inference slots",
                        hint: "Number of requests that can run in parallel (1–8)."
                    ) {
                        Stepper(
                            value: $viewModel.editableConfig.maxConcurrentInferenceSlots,
                            in: 1 ... 8
                        ) {
                            Text("\(viewModel.editableConfig.maxConcurrentInferenceSlots)")
                                .monospacedDigit()
                        }
                    }
                    SettingsField(
                        label: "Inference queue depth",
                        hint: "Maximum requests queued while all slots are busy (0 = unlimited)."
                    ) {
                        Stepper(
                            value: $viewModel.editableConfig.maxInferenceQueueDepth,
                            in: 0 ... 256
                        ) {
                            Text("\(viewModel.editableConfig.maxInferenceQueueDepth)")
                                .monospacedDigit()
                        }
                    }
                    SettingsField(
                        label: "Max prompt tokens",
                        hint: "Reject local chat requests whose prompt exceeds this many tokens, before prefill. Empty disables the bound."
                    ) {
                        TextField("unlimited", text: maxPromptTokensBinding)
                            .monospacedDigit()
                            .frame(maxWidth: 120)
                    }
                    SettingsField(
                        label: "Max queue wait (ms)",
                        hint: "Fail a queued request that waited longer than this instead of starting it. Empty disables the bound."
                    ) {
                        TextField("unlimited", text: maxQueueWaitMsBinding)
                            .monospacedDigit()
                            .frame(maxWidth: 120)
                    }
                    SettingsDivider()
                    SettingsField(
                        label: "Max cached models",
                        hint: "Maximum MLX models kept in memory at once. Older models are evicted LRU when exceeded."
                    ) {
                        Stepper(
                            value: $viewModel.editableConfig.maxCachedModels,
                            in: 1 ... 8
                        ) {
                            Text("\(viewModel.editableConfig.maxCachedModels)")
                                .monospacedDigit()
                        }
                    }
                    SettingsField(
                        label: "Model idle timeout",
                        hint: "Seconds of inactivity before an unused cached model is unloaded (0 = never unload on idle)."
                    ) {
                        Stepper(
                            value: $viewModel.editableConfig.modelIdleTimeoutSeconds,
                            in: 0 ... 86400,
                            step: 60
                        ) {
                            Text(
                                viewModel.editableConfig.modelIdleTimeoutSeconds == 0
                                    ? "Never"
                                    : "\(viewModel.editableConfig.modelIdleTimeoutSeconds)s"
                            )
                            .monospacedDigit()
                        }
                    }
                    SettingsDivider()
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(
                            label: "Local top-p",
                            hint: "Optional default nucleus sampling value. Leave empty for automatic default."
                        ) {
                            StyledSettingsTextField(text: localTopPBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                        SettingsField(
                            label: "Local KV bits",
                            hint: "Optional KV quantization override, for example 8. Leave empty for auto policy."
                        ) {
                            StyledSettingsTextField(text: localKVBitsBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(
                            label: "KV group size",
                            hint: "Optional group size override for quantized KV cache."
                        ) {
                            StyledSettingsTextField(text: localKVGroupSizeBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                        SettingsField(
                            label: "Quantized KV start",
                            hint: "Optional token offset where KV quantization begins."
                        ) {
                            StyledSettingsTextField(text: localQuantizedKVStartBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(
                            label: "Max KV size",
                            hint: "Optional maximum KV cache size in tokens."
                        ) {
                            StyledSettingsTextField(text: localMaxKVSizeBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                        SettingsField(
                            label: "Prefill step size",
                            hint: "Optional prefill chunk size override."
                        ) {
                            StyledSettingsTextField(text: localPrefillStepSizeBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        SettingsField(
                            label: "Wired memory limit",
                            hint: "Optional wired memory limit in MB for MLX model allocation (macOS 26+). Leave empty for automatic."
                        ) {
                            StyledSettingsTextField(text: localWiredLimitMBBinding, placeholder: "auto")
                        }
                        .frame(maxWidth: .infinity)
                        Spacer()
                            .frame(maxWidth: .infinity)
                    }
                    TagBadge(text: "Requires restart")
                }
            }

            SettingsSection(
                title: "Prefix Cache",
                icon: "externaldrive.fill",
                description: "Disk cache persists prefix KV blocks on SSD for cross-restart reuse. Cached prompts are stored on disk."
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsToggle(
                        title: "Enable SSD disk cache",
                        description: "Opt-in cold tier for prefix retention across server restarts.",
                        isOn: $viewModel.editableConfig.enableDiskCache
                    )
                    SettingsField(
                        label: "Disk cache directory",
                        hint: "Must stay under ~/.llmserverplus. Leave empty for ~/.llmserverplus/disk-cache."
                    ) {
                        StyledSettingsTextField(text: diskCacheDirectoryBinding, placeholder: "default")
                    }
                    SettingsField(
                        label: "Disk cache size limit (GB)",
                        hint: "Maximum disk space for cached prefix blocks."
                    ) {
                        StyledSettingsTextField(text: diskCacheMaxGBBinding, placeholder: "10")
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

    private var providersContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSubsection(label: "Configured") {
                if viewModel.config.providers.isEmpty {
                    SettingsEmptyState(
                        title: "No providers configured",
                        subtitle: "Add a remote OpenAI-compatible or Anthropic-compatible provider.",
                        systemImage: "cloud.slash"
                    )
                    .padding(.leading, 11)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        List {
                            ForEach(viewModel.config.providers, id: \.name) { provider in
                                let health = viewModel.providerDiagnostics.first(
                                    where: { $0.name == provider.name }
                                )?.state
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
                                    },
                                    onRemove: {
                                        Task { try? await viewModel.removeProvider(name: provider.name) }
                                    }
                                )
                            }
                            .onMove { fromOffsets, toOffset in
                                viewModel.moveProvider(fromOffsets: fromOffsets, toOffset: toOffset)
                            }
                        }
                        .listStyle(.plain)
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
        }
        .sheet(isPresented: $showProviderSheet) {
            ProviderFormSheet(editing: editingProvider) { name, baseURL, apiKey, env, headers, enabled in
                try await viewModel.upsertProvider(
                    editingName: editingProvider?.name,
                    name: name,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    env: env,
                    headers: headers,
                    enabled: enabled
                )
            }
        }
    }

    private var mcpContent: some View {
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
                    Text(mcpConnectionEndpoint)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("mcp.connection.endpoint")
                    Spacer(minLength: 0)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(mcpConnectionEndpoint, forType: .string)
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
                                diagnostic: viewModel.mcpDiagnostics.first(where: { $0.name == server.name }),
                                onEdit: {
                                    editingMCPServer = server
                                },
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
                            editingMCPServer = MCPServerConfig(name: "", transport: .stdio)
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
        .sheet(item: $editingMCPServer) { server in
            let editingServer = server.name.isEmpty ? nil : server
            let editingName = server.name.isEmpty ? nil : server.name
            MCPServerFormSheet(editing: editingServer) { name, transport, command, arguments, url, toolPrefix, environment, headers, enabled in
                try await viewModel.upsertMCPServer(
                    editingName: editingName,
                    name: name,
                    transport: transport,
                    command: command,
                    arguments: arguments,
                    url: url,
                    toolPrefix: toolPrefix,
                    environment: environment,
                    headers: headers,
                    enabled: enabled
                )
            }
        }
    }

    private var mcpConnectionEndpoint: String {
        viewModel.mcpConnectionEndpoint
    }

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
            if groups[p] == nil {
                order.append(p)
            }
            groups[p, default: []].append(model)
        }
        return order.compactMap { name in
            groups[name].map { (name, $0) }
        }
    }

    private func expandedBinding(provider: String, collapsed: Binding<Set<String>>) -> Binding<Bool> {
        Binding(
            get: { !collapsed.wrappedValue.contains(provider) || !modelSearchText.isEmpty },
            set: {
                if $0 {
                    collapsed.wrappedValue.remove(provider)
                } else {
                    collapsed.wrappedValue.insert(provider)
                }
            }
        )
    }

    private func modelsSubsection(
        label: String,
        isCollapsed: Binding<Bool>,
        @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isCollapsed.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 4, height: 14)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isCollapsed.wrappedValue ? 0 : 90))
                    Text(label.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .tracking(0.55)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isCollapsed.wrappedValue || !modelSearchText.isEmpty {
                content()
                    .padding(.leading, 11)
            }
        }
    }

    private var modelsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Search models...", text: $modelSearchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))

            if
                viewModel.discoveredLocalModels.isEmpty,
                viewModel.discoveredRemoteModels.isEmpty,
                viewModel.loadingRemoteProviders.isEmpty,
                !viewModel.config.providers.contains(where: \.enabled)
            {
                SettingsEmptyState(
                    title: "No models found",
                    subtitle: "Place MLX model directories (containing config.json) in your models directory.",
                    systemImage: "cube.transparent"
                )
            } else {
                let localGroups = providerGroups(from: filteredLocalModels)
                let remoteGroups = providerGroups(from: filteredRemoteModels)
                let enabledProviderNames = viewModel.config.providers.filter(\.enabled).map(\.name)
                let groupsByProvider = Dictionary(uniqueKeysWithValues: remoteGroups.map { ($0.provider, $0.models) })
                let leftoverRemoteGroups = remoteGroups.filter { !enabledProviderNames.contains($0.provider) }
                let showRemote = !enabledProviderNames.isEmpty
                    || !remoteGroups.isEmpty
                    || !viewModel.loadingRemoteProviders.isEmpty

                if !viewModel.discoveredLocalModels.isEmpty {
                    modelsSubsection(
                        label: "Local (\(viewModel.discoveredLocalModels.count))",
                        isCollapsed: $localModelsCollapsed
                    ) {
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
                                        isExpanded: expandedBinding(
                                            provider: group.provider,
                                            collapsed: $collapsedLocalProviders
                                        )
                                    )
                                }
                            }
                        }
                    }
                }

                if showRemote {
                    if !viewModel.discoveredLocalModels.isEmpty {
                        SettingsDivider()
                    }
                    modelsSubsection(
                        label: "Remote (\(viewModel.discoveredRemoteModels.count))",
                        isCollapsed: $remoteModelsCollapsed
                    ) {
                        VStack(spacing: 0) {
                            ForEach(enabledProviderNames, id: \.self) { provider in
                                let models = groupsByProvider[provider] ?? []
                                if viewModel.loadingRemoteProviders.contains(provider), models.isEmpty {
                                    HStack(spacing: 8) {
                                        Text(provider)
                                            .font(.system(size: 13, weight: .medium))
                                        Spacer()
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                    .padding(.vertical, 8)
                                } else if modelSearchText.isEmpty || !models.isEmpty {
                                    ProviderGroupSection(
                                        provider: provider,
                                        models: models,
                                        isExpanded: expandedBinding(
                                            provider: provider,
                                            collapsed: $collapsedRemoteProviders
                                        )
                                    )
                                }
                            }
                            ForEach(leftoverRemoteGroups, id: \.provider) { group in
                                ProviderGroupSection(
                                    provider: group.provider,
                                    models: group.models,
                                    isExpanded: expandedBinding(
                                        provider: group.provider,
                                        collapsed: $collapsedRemoteProviders
                                    )
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private var inferenceEntries: [RequestLogEntry] {
        viewModel.inferenceLog
    }

    private var filteredSortedInferenceEntries: [RequestLogEntry] {
        let searched: [RequestLogEntry] = if insightsSummarySearchText.isEmpty {
            inferenceEntries
        } else {
            inferenceEntries.filter { entry in
                entry.model?.localizedCaseInsensitiveContains(insightsSummarySearchText) ?? false
            }
        }
        return InsightsStats.sort(searched, by: insightsSortColumn, ascending: insightsSortAscending)
    }

    private var filteredLogEntries: [RequestLogEntry] {
        guard !insightsLogsSearchText.isEmpty else { return viewModel.requestLog }
        return viewModel.requestLog.filter { entry in
            entry.method.localizedCaseInsensitiveContains(insightsLogsSearchText) ||
                entry.path.localizedCaseInsensitiveContains(insightsLogsSearchText) ||
                String(entry.statusCode).contains(insightsLogsSearchText) ||
                (entry.model?.localizedCaseInsensitiveContains(insightsLogsSearchText) ?? false)
        }
    }

    private var insightsContent: some View {
        VStack(spacing: 0) {
            insightsSubTabPicker
            Divider()
            switch insightsSubTab {
            case .summary: insightsSummaryContent
            case .logs: insightsLogsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var insightsSubTabPicker: some View {
        ZStack {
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
            HStack {
                Spacer()
                SearchField(
                    placeholder: "Search...",
                    text: insightsSubTab == .summary ? $insightsSummarySearchText : $insightsLogsSearchText
                )
                .frame(width: 180)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var insightsSummaryContent: some View {
        let stats = InsightsStats(entries: filteredSortedInferenceEntries)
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

            if filteredSortedInferenceEntries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(inferenceEntries.isEmpty ? "No inference requests yet" : "No results")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(
                        inferenceEntries.isEmpty
                            ? "Make a /v1/chat/completions or /v1/messages request to see data here."
                            : "Try a different search term."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredSortedInferenceEntries) { entry in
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
            insightsSortHeaderButton("Date", column: .date, width: 130, alignment: .leading, leadingPad: 16)
            insightsSortHeaderButton("Model", column: .model, width: nil, alignment: .leading, leadingPad: 0)
            insightsSortHeaderButton("Prompt", column: .prompt, width: 72, alignment: .trailing, leadingPad: 0)
            insightsSortHeaderButton("Completion", column: .completion, width: 84, alignment: .trailing, leadingPad: 0)
            insightsSortHeaderButton("Speed", column: .speed, width: 80, alignment: .trailing, leadingPad: 0)
            insightsSortHeaderButton(
                "Status",
                column: .status,
                width: 72,
                alignment: .trailing,
                leadingPad: 0,
                trailingPad: 16
            )
        }
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    private func insightsSortHeaderButton(
        _ title: String,
        column: InsightsSortColumn,
        width: CGFloat?,
        alignment: Alignment,
        leadingPad: CGFloat,
        trailingPad: CGFloat = 0
    ) -> some View {
        Button {
            if insightsSortColumn == column {
                insightsSortAscending.toggle()
            } else {
                insightsSortColumn = column
                insightsSortAscending = column == .date ? false : true
            }
        } label: {
            HStack(spacing: 2) {
                if alignment == .trailing {
                    Spacer(minLength: 0)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: insightsSortColumn == column && insightsSortAscending ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .opacity(insightsSortColumn == column ? 1 : 0)
                if alignment == .leading {
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, leadingPad)
            .padding(.trailing, trailingPad)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var insightsBottomBar: some View {
        HStack {
            let count = filteredSortedInferenceEntries.count
            let total = inferenceEntries.count
            if !insightsSummarySearchText.isEmpty, count != total {
                Text("\(count) of \(total) inference record\(total == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(total) inference record\(total == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var insightsLogsContent: some View {
        List {
            if filteredLogEntries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: insightsLogsSearchText.isEmpty ? "list.bullet.clock" : "magnifyingglass")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(insightsLogsSearchText.isEmpty ? "No requests logged" : "No results")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(
                        insightsLogsSearchText
                            .isEmpty ? "All server requests appear here after they are handled." :
                            "Try a different search term."
                    )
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
        .onAppear { Task { await viewModel.fetchLog() } }
    }
}
