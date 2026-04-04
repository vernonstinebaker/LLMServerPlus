import LLMServerModels
import SwiftUI

public struct OnboardingView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State private var port: String
    @State private var expose = false

    public init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
        _port = State(initialValue: String(viewModel.editableConfig.port))
    }

    public var body: some View {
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
                        description: "Configure the essentials first. You can refine these later in Settings."
                    ) {
                        VStack(alignment: .leading, spacing: 16) {
                            SettingsField(
                                label: "Models Directory",
                                hint: "Folder that contains your local MLX model directories"
                            ) {
                                DirectoryPickerField(path: $viewModel.editableConfig.modelsDirectory)
                            }

                            SettingsField(label: "Port", hint: "Default OpenAI-compatible port is 5801") {
                                StyledSettingsTextField(text: $port, placeholder: "5801")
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
                            Task {
                                do {
                                    try await viewModel.completeOnboarding(
                                        modelsDirectory: viewModel.editableConfig.modelsDirectory,
                                        port: port,
                                        expose: expose
                                    )
                                } catch {
                                    viewModel.lastError = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(SettingsButtonStyle(isPrimary: true))
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 520, height: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
