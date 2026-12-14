import SwiftUI

struct ModelsSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var modelSearchText = ""
    // periphery:ignore
    @State private var collapsedLocalProviders: Set<String> = []
    // periphery:ignore
    @State private var collapsedRemoteProviders: Set<String> = []
    // periphery:ignore
    @State private var localModelsCollapsed = false
    // periphery:ignore
    @State private var remoteModelsCollapsed = false

    private var filteredLocalModels: [LocalModelInfo] {
        guard !modelSearchText.isEmpty else { return viewModel.discoveredLocalModels }
        return viewModel.discoveredLocalModels.filter { $0.name.localizedCaseInsensitiveContains(modelSearchText) }
    }

    private var filteredRemoteModels: [LocalModelInfo] {
        guard !modelSearchText.isEmpty else { return viewModel.discoveredRemoteModels }
        return viewModel.discoveredRemoteModels.filter { $0.name.localizedCaseInsensitiveContains(modelSearchText) }
    }

    var body: some View {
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
                populatedModelsContent
            }
        }
    }

    @ViewBuilder private var populatedModelsContent: some View {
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
                localGroupsView(localGroups)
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
                remoteGroupsView(
                    enabledProviderNames: enabledProviderNames,
                    groupsByProvider: groupsByProvider,
                    leftoverRemoteGroups: leftoverRemoteGroups
                )
            }
        }
    }

    private func localGroupsView(_ localGroups: [(provider: String, models: [LocalModelInfo])]) -> some View {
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

    private func remoteGroupsView(
        enabledProviderNames: [String],
        groupsByProvider: [String: [LocalModelInfo]],
        leftoverRemoteGroups: [(provider: String, models: [LocalModelInfo])]
    ) -> some View {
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
                        isExpanded: expandedBinding(provider: provider, collapsed: $collapsedRemoteProviders)
                    )
                }
            }
            ForEach(leftoverRemoteGroups, id: \.provider) { group in
                ProviderGroupSection(
                    provider: group.provider,
                    models: group.models,
                    isExpanded: expandedBinding(provider: group.provider, collapsed: $collapsedRemoteProviders)
                )
            }
        }
    }

    private func providerGroups(from models: [LocalModelInfo]) -> [(provider: String, models: [LocalModelInfo])] {
        var groups: [String: [LocalModelInfo]] = [:]
        var order: [String] = []
        for model in models {
            if groups[model.provider] == nil {
                order.append(model.provider)
            }
            groups[model.provider, default: []].append(model)
        }
        return order.compactMap { name in groups[name].map { (name, $0) } }
    }

    private func expandedBinding(provider: String, collapsed: Binding<Set<String>>) -> Binding<Bool> {
        Binding(
            get: { !collapsed.wrappedValue.contains(provider) || !modelSearchText.isEmpty },
            set: { expanded in
                if expanded {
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
}
