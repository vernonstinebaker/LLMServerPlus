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

public struct SettingsView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var selectedTab: SettingsTab = .dashboard
    @State private var activeAlert: SettingsAlert?

    public init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(
                viewModel: viewModel,
                selectedTab: $selectedTab,
                onSelectAlert: { activeAlert = $0 }
            )
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
                .ignoresSafeArea(edges: .top)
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
        .onAppear { handleOnAppear() }
        .onDisappear {
            viewModel.setSettingsPolling(false)
            viewModel.setInsightsPolling(false)
        }
        .sheet(isPresented: $viewModel.showingAbout) {
            AboutView(viewModel: viewModel)
        }
        .alert(
            activeAlert?.title ?? "",
            isPresented: Binding(get: { activeAlert != nil }, set: { if !$0 { activeAlert = nil } }),
            presenting: activeAlert
        ) { alert in
            Button(alert.confirmLabel, role: .destructive) { confirmAlert(alert) }
            Button("Cancel", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    private var contentArea: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader(title: selectedTab.rawValue, description: selectedTab.description)

            switch selectedTab {
            case .dashboard:
                SettingsScrollPage(lastError: viewModel.lastError) {
                    DashboardSettingsTabView(
                        viewModel: viewModel,
                        selectedTab: $selectedTab,
                        onRequestUnloadModels: { activeAlert = .unloadModels }
                    )
                } refresh: {
                    await viewModel.refreshDiagnostics()
                    if viewModel.config.mcpServers.contains(where: \.enabled) {
                        await viewModel.refreshMCPDiagnostics()
                    }
                }
            case .server:
                SettingsScrollPage(lastError: viewModel.lastError) {
                    ServerSettingsTabView(viewModel: viewModel)
                }
            case .providers:
                ProvidersSettingsTabView(viewModel: viewModel)
            case .mcp:
                SettingsScrollPage(lastError: viewModel.lastError) {
                    MCPSettingsTabView(viewModel: viewModel)
                } refresh: {
                    await viewModel.refreshMCPDiagnostics(forceConnect: true)
                }
            case .models:
                SettingsScrollPage(lastError: viewModel.lastError) {
                    ModelsSettingsTabView(viewModel: viewModel)
                } refresh: {
                    viewModel.scanModels()
                    await viewModel.refreshModelsDiagnostics()
                }
            case .insights:
                InsightsSettingsTabView(viewModel: viewModel)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func handleOnAppear() {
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
        case .server:
            break
        }
    }

    private func confirmAlert(_ alert: SettingsAlert) {
        switch alert {
        case .unloadModels:
            Task { await viewModel.unloadCachedModels() }
        case .quitMenuBar:
            viewModel.quitMenuBar()
        case .quitAll:
            viewModel.quitAll()
        }
    }
}

private struct SettingsScrollPage<Content: View>: View {
    let lastError: String?
    let content: Content
    let refresh: (() async -> Void)?

    init(
        lastError: String?,
        @ViewBuilder content: () -> Content,
        refresh: (() async -> Void)? = nil
    ) {
        self.lastError = lastError
        self.content = content()
        self.refresh = refresh
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lastError, !lastError.isEmpty {
                    InlineErrorView(message: lastError)
                        .padding(.bottom, 16)
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .refreshable {
            await refresh?()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
