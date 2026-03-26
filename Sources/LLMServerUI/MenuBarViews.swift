import SwiftUI
import LLMServerModels

public struct MenuBarRootView: View {
    @ObservedObject var viewModel: MenuBarViewModel

    public init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        Group {
            if viewModel.needsOnboarding {
                OnboardingView(viewModel: viewModel)
            } else {
                MenuBarContentView(viewModel: viewModel)
            }
        }
        .frame(width: 380)
        .padding(14)
    }
}

struct OnboardingView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var modelsDirectory: String
    @State private var port: String
    @State private var expose = false

    init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
        _modelsDirectory = State(initialValue: viewModel.editableModelsDirectory)
        _port = State(initialValue: viewModel.editablePort)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Welcome to LLMServerPlus")
                .font(.title3)
                .fontWeight(.semibold)
            Text("Choose where your models live and how the local server should listen. You can change everything later in Settings.")
                .foregroundStyle(.secondary)

            TextField("Models directory", text: $modelsDirectory)
                .textFieldStyle(.roundedBorder)
            TextField("Port", text: $port)
                .textFieldStyle(.roundedBorder)
            Toggle("Allow LAN access", isOn: $expose)

            if let lastError = viewModel.lastError {
                Text(lastError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            Button("Finish Setup") {
                do {
                    try viewModel.completeOnboarding(modelsDirectory: modelsDirectory, port: port, expose: expose)
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

struct MenuBarContentView: View {
    @ObservedObject var viewModel: MenuBarViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusSection
                settingsSection
                providersSection
                mcpSection
                actionsSection
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(viewModel.isRunning ? Color.green : Color.red)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text("LLMServerPlus")
                    .font(.headline)
                Text(viewModel.serverStatusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if viewModel.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var statusSection: some View {
        section("Status") {
            detailRow("Endpoint", value: viewModel.endpointText)
            detailRow("Models", value: viewModel.config.modelsDirectory)
            detailRow("MCP", value: viewModel.mcpSummaryText)
            if let lastError = viewModel.lastError, !lastError.isEmpty {
                Text(lastError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var settingsSection: some View {
        section("Settings") {
            TextField("Port", text: $viewModel.editablePort)
                .textFieldStyle(.roundedBorder)
            TextField("Models directory", text: $viewModel.editableModelsDirectory)
                .textFieldStyle(.roundedBorder)
            TextField("Listen host", text: $viewModel.editableListenHost)
                .textFieldStyle(.roundedBorder)
            Toggle("Enable MCP", isOn: $viewModel.editableMCPEnabled)
            Button("Save Settings") {
                do {
                    try viewModel.saveSettings()
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
        }
    }

    private var providersSection: some View {
        section("Providers") {
            ForEach(viewModel.config.providers, id: \.name) { provider in
                HStack {
                    VStack(alignment: .leading) {
                        Text(provider.name)
                        Text(provider.baseURL)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") {
                        try? viewModel.removeProvider(name: provider.name)
                    }
                }
            }
            TextField("Provider name", text: $viewModel.editableProviderName)
                .textFieldStyle(.roundedBorder)
            TextField("Provider base URL", text: $viewModel.editableProviderURL)
                .textFieldStyle(.roundedBorder)
            SecureField("Provider API key", text: $viewModel.editableProviderKey)
                .textFieldStyle(.roundedBorder)
            Button("Add Provider") {
                do {
                    try viewModel.addProvider()
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
        }
    }

    private var mcpSection: some View {
        section("MCP Servers") {
            ForEach(viewModel.config.mcpServers, id: \.name) { server in
                HStack {
                    VStack(alignment: .leading) {
                        Text(server.name)
                        Text(server.transport == .stdio ? (server.command ?? "") : (server.url ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove") {
                        try? viewModel.removeMCPServer(name: server.name)
                    }
                }
            }
            Picker("Transport", selection: $viewModel.editableMCPTransport) {
                Text("stdio").tag(MCPServerConfig.Transport.stdio)
                Text("http").tag(MCPServerConfig.Transport.streamableHTTP)
            }
            .pickerStyle(.segmented)
            TextField("MCP name", text: $viewModel.editableMCPName)
                .textFieldStyle(.roundedBorder)
            if viewModel.editableMCPTransport == .stdio {
                TextField("Command", text: $viewModel.editableMCPCommand)
                    .textFieldStyle(.roundedBorder)
            } else {
                TextField("URL", text: $viewModel.editableMCPURL)
                    .textFieldStyle(.roundedBorder)
            }
            Button("Add MCP Server") {
                do {
                    try viewModel.addMCPServer()
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
        }
    }

    private var actionsSection: some View {
        section("Actions") {
            HStack {
                Button(viewModel.isRunning ? "Stop Server" : "Start Server") {
                    Task { await viewModel.toggleServer() }
                }
                Button("Reload") {
                    viewModel.reload()
                }
            }
            HStack {
                Button("Open Models") {
                    viewModel.openModelsDirectory()
                }
                Button("Reveal Config") {
                    viewModel.revealConfig()
                }
                Button("Quit") {
                    viewModel.quit()
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }
}
