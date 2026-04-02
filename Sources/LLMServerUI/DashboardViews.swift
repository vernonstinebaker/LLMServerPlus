import AppKit
import SwiftUI
import LLMServerModels

struct DashboardServerStatusCard: View {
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

struct DashboardStatCard: View {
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

struct DashboardActionButtonStyle: ButtonStyle {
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
