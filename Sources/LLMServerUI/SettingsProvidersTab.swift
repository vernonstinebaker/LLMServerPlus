import LLMServerModels
import SwiftUI

private enum ProviderSheetMode: Identifiable {
    case add
    case edit(RemoteProviderConfig)

    var id: String {
        switch self {
        case .add: "add"
        case let .edit(provider): "edit:\(provider.name)"
        }
    }

    var editingProvider: RemoteProviderConfig? {
        switch self {
        case .add: nil
        case let .edit(provider): provider
        }
    }
}

struct ProvidersSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var sheetMode: ProviderSheetMode?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let lastError = viewModel.lastError, !lastError.isEmpty {
                InlineErrorView(message: lastError)
                    .padding(.bottom, 16)
            }
            content
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .refreshable {
            await viewModel.refreshProviderDiagnostics()
        }
        .sheet(item: $sheetMode) { mode in
            ProviderFormSheet(editing: mode.editingProvider) { name, baseURL, apiKey, env, headers, enabled in
                try await viewModel.upsertProvider(
                    editingName: mode.editingProvider?.name,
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

    private var content: some View {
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
                                let health = viewModel.providerDiagnostics.first {
                                    $0.name == provider.name
                                }?.state
                                ProviderCard(
                                    title: provider.name,
                                    detail: provider.baseURL,
                                    badge: "Remote",
                                    icon: "cloud.fill",
                                    healthState: health,
                                    isEnabled: provider.enabled,
                                    onEdit: { sheetMode = .edit(provider) },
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
                                sheetMode = .add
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
    }
}
