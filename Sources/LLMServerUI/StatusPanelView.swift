import AppKit
import SwiftUI
import LLMServerModels

public struct StatusPanelView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    let actions: any MenuBarActionPerforming
    @State private var copied = false

    public init(viewModel: MenuBarViewModel, actions: any MenuBarActionPerforming) {
        self.viewModel = viewModel
        self.actions = actions
    }

    private var serverURL: String {
        "http://\(viewModel.endpointText)"
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            if !viewModel.config.providers.isEmpty || !viewModel.config.mcpServers.isEmpty {
                serviceHealthSection
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            Divider().opacity(0.4)
            actionBar
        }
        .frame(width: 320)
        .background(.ultraThinMaterial)
    }

    private var serviceHealthSection: some View {
        HStack(spacing: 8) {
            if !viewModel.config.providers.isEmpty {
                ServiceHealthPill(label: "Providers", state: viewModel.effectiveProviderState)
            }
            if !viewModel.config.mcpServers.isEmpty {
                ServiceHealthPill(label: "MCP", state: viewModel.effectiveMCPState)
            }
            Spacer()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            appIcon
            statusInfo
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var appIcon: some View {
        Image(systemName: "bolt.horizontal.circle.fill")
            .font(.system(size: 24))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.accentColor)
            .frame(width: 40, height: 40)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.accentColor.opacity(0.15), location: 0),
                                .init(color: Color.accentColor.opacity(0.05), location: 1),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 1)
                    )
            )
    }

    private var statusInfo: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("LLMServerPlus")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("v\(appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                statusDot
            }

            copyableURL
        }
    }

    private var statusDot: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(viewModel.endpointReachable ? Color.green : Color.red)
                .frame(width: 7, height: 7)
                .shadow(color: viewModel.endpointReachable ? .green.opacity(0.5) : .red.opacity(0.3), radius: 4)
            Text(viewModel.endpointReachable ? "Running" : "Stopped")
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(viewModel.endpointReachable ? .green : .red)
    }

    private var copyableURL: some View {
        HStack(spacing: 6) {
            Text(serverURL)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(viewModel.endpointReachable ? .secondary : .tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(serverURL, forType: .string)
                withAnimation { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    withAnimation { copied = false }
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10))
                    .foregroundStyle(copied ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .help("Copy URL")
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            toggleButton
            if viewModel.isServerAvailable {
                reloadButton
            }
            Spacer()
            if viewModel.isServerAvailable {
                CircularIconButton(systemName: "xmark.circle", help: "Stop Server & Quit") {
                    actions.quitAndStopServerFromUI()
                }
            }
            CircularIconButton(systemName: "gearshape", help: "Settings") {
                actions.showSettings()
            }
            CircularIconButton(systemName: "power", help: "Quit App (server keeps running)") {
                viewModel.quit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private var reloadButton: some View {
        Button {
            actions.reloadServerFromUI()
        } label: {
            secondaryPillLabel("Reload", icon: "arrow.clockwise")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var toggleButton: some View {
        if viewModel.needsOnboarding {
            Button { actions.showOnboarding() } label: {
                pillLabel("Set Up", icon: "sparkles")
            }
            .buttonStyle(.plain)
        } else {
            Button {
                if viewModel.endpointReachable {
                    actions.stopServerFromUI()
                } else {
                    actions.startServerFromUI()
                }
            } label: {
                if viewModel.isBusy {
                    pillLabel("Working...", icon: "arrow.2.circlepath")
                } else {
                    pillLabel(
                        viewModel.endpointReachable ? "Stop" : "Start",
                        icon: viewModel.endpointReachable ? "stop.fill" : "play.fill"
                    )
                }
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canToggleServer)
            .opacity(viewModel.canToggleServer ? 1 : 0.5)
        }
    }

    private func pillLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.gradient)
        )
    }

    private func secondaryPillLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary)
        )
    }
}
