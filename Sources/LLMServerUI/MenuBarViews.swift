import AppKit
import SwiftUI

@MainActor
public protocol MenuBarActionPerforming: AnyObject {
    func startServerFromUI()
    func stopServerFromUI()
    // periphery:ignore
    func quitAndStopServerFromUI()
    func showSettings()
    func showOnboarding()
}

struct GlassSurface: View {
    let cornerRadius: CGFloat
    var emphasis = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(emphasis ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.thinMaterial))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(emphasis ? 0.16 : 0.1), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.08), radius: emphasis ? 16 : 10, x: 0, y: emphasis ? 8 : 4)
    }
}

struct InputSurface: View {
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.thinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

struct DirectoryPickerField: View {
    @Binding var path: String

    var body: some View {
        HStack(spacing: 10) {
            Text(path)
                .font(.system(size: 13, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background {
                    InputSurface(cornerRadius: 12)
                }

            Button("Browse") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = false
                panel.canCreateDirectories = true
                if panel.runModal() == .OK, let url = panel.url {
                    path = url.path
                }
            }
            .buttonStyle(SettingsButtonStyle())
        }
    }
}

struct SettingsButtonStyle: ButtonStyle {
    let isPrimary: Bool

    init(isPrimary: Bool = false) {
        self.isPrimary = isPrimary
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isPrimary ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isPrimary ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.thinMaterial))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(
                                isPrimary ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    )
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.snappy(duration: 0.16), value: configuration.isPressed)
    }
}

struct StyledSettingsTextField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background {
                InputSurface(cornerRadius: 12)
            }
    }
}

struct StyledSecureSettingsTextField: View {
    @Binding var text: String
    let placeholder: String
    @State private var revealText = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealText {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                } else {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.tertiary))
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .regular))

            Button {
                revealText.toggle()
            } label: {
                Image(systemName: revealText ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(revealText ? "Hide API key" : "Show API key")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background {
            InputSurface(cornerRadius: 12)
        }
    }
}

struct StatusPill: View {
    let title: String
    let color: Color
    let systemImage: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            Capsule()
                .fill(color.opacity(0.1))
                .overlay(
                    Capsule()
                        .stroke(color.opacity(0.2), lineWidth: 1)
                )
        }
    }
}

struct CircularIconButton: View {
    let systemName: String
    let help: String?
    let action: () -> Void

    @State private var isHovered = false

    init(systemName: String, help: String? = nil, action: @escaping () -> Void) {
        self.systemName = systemName
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial.opacity(isHovered ? 0.95 : 0.8))

                if isHovered {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.1), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

                Image(systemName: systemName)
                    .font(.system(size: 14))
                    .foregroundStyle(isHovered ? Color.accentColor : .primary)
            }
            .frame(width: 28, height: 28)
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.2 : 0.12),
                                Color.primary.opacity(isHovered ? 0.15 : 0.1)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: isHovered ? Color.accentColor.opacity(0.15) : .clear,
                radius: 4, x: 0, y: 1
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(help ?? "")
    }
}
