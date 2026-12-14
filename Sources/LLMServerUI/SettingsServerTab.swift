import LLMServerModels
import SwiftUI

struct ServerSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            networkSection
            storageSection
            securitySection
            loggingAndFeaturesRow
            inferenceSection
            prefixCacheSection
            actionButtons
        }
    }

    private var networkSection: some View {
        SettingsSection(title: "Network", icon: "network") {
            HStack(alignment: .top, spacing: 10) {
                SettingsField(label: "Listen Host", hint: "127.0.0.1 for local only, 0.0.0.0 for LAN") {
                    StyledSettingsTextField(text: $viewModel.editableConfig.listenHost, placeholder: "127.0.0.1")
                }
                .frame(maxWidth: .infinity)
                SettingsField(label: "Port") {
                    StyledSettingsTextField(text: portStringBinding, placeholder: "5801")
                }
                .frame(width: 80)
            }
        }
    }

    private var storageSection: some View {
        SettingsSection(title: "Storage", icon: "internaldrive.fill") {
            SettingsField(label: "Models Directory", hint: "Folder that contains local MLX model directories") {
                DirectoryPickerField(path: $viewModel.editableConfig.modelsDirectory)
            }
        }
    }

    private var securitySection: some View {
        SettingsSection(title: "Security", icon: "lock.fill") {
            SettingsField(
                label: "Auth Token",
                hint: "Require Bearer token on all requests. Leave empty to disable."
            ) {
                StyledSecureSettingsTextField(text: authTokenBinding, placeholder: "Optional secret token")
            }
        }
    }

    private var loggingAndFeaturesRow: some View {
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
}
