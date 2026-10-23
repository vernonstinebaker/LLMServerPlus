import AppKit
import SwiftUI

public struct AboutView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @Environment(\.dismiss)
    private var dismiss

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    public init(viewModel: MenuBarViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 16)
            .padding(.trailing, 16)

            VStack(spacing: 20) {
                Image(systemName: "server.rack")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 72, height: 72)
                    .background {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.accentColor.opacity(0.1))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 1)
                            )
                    }

                VStack(spacing: 6) {
                    Text("LLMServerPlus")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Version \(VersionDisplay.formatted(marketingVersion: appVersion, commit: buildNumber))")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "network")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .frame(width: 16)
                        Text("http://\(viewModel.endpointText)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background { InputSurface(cornerRadius: 12) }
                .padding(.horizontal, 32)
            }
            .padding(.bottom, 32)
        }
        .frame(width: 320)
    }
}
