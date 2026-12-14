import SwiftUI

struct DashboardSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @Binding var selectedTab: SettingsTab
    let onRequestUnloadModels: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            DashboardServerStatusCard(viewModel: viewModel)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                DashboardStatCard(
                    icon: "cloud.fill",
                    iconColor: .purple,
                    count: viewModel.config.providers.count,
                    label: "Providers",
                    healthState: viewModel.config.providers.isEmpty ? nil : viewModel.effectiveProviderState,
                    onTap: viewModel.config.providers.isEmpty ? nil : {
                        withAnimation(.easeOut(duration: 0.2)) { selectedTab = .providers }
                    }
                )
                DashboardStatCard(
                    icon: "wrench.and.screwdriver.fill",
                    iconColor: .orange,
                    count: viewModel.config.mcpServers.count,
                    label: "MCP Servers",
                    healthState: viewModel.config.mcpServers.isEmpty ? nil : viewModel.effectiveMCPState,
                    onTap: viewModel.config.mcpServers.isEmpty ? nil : {
                        withAnimation(.easeOut(duration: 0.2)) { selectedTab = .mcp }
                    }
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

                        Button(action: onRequestUnloadModels) {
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
}
