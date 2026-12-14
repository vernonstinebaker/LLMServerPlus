import AppKit
import SwiftUI

enum SettingsAlert: Identifiable {
    case unloadModels
    case quitMenuBar
    case quitAll

    var id: Self { self }

    var title: String {
        switch self {
        case .unloadModels: "Unload Cached Models?"
        case .quitMenuBar: "Quit Menubar App?"
        case .quitAll: "Stop Server & Quit?"
        }
    }

    var confirmLabel: String {
        switch self {
        case .unloadModels: "Unload"
        case .quitMenuBar: "Quit Menubar"
        case .quitAll: "Stop Server & Quit"
        }
    }

    var message: String {
        switch self {
        case .unloadModels:
            "Clears all locally cached MLX models from memory. The next request will reload models from disk."
        case .quitMenuBar:
            "The server will keep running. You can restart the menubar app at any time."
        case .quitAll:
            "This will stop the server and quit the menubar app. Any in-progress requests will be interrupted."
        }
    }
}

struct SettingsSidebar: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @Binding var selectedTab: SettingsTab
    let onSelectAlert: (SettingsAlert) -> Void
    @State private var sidebarCollapsed = false
    @Namespace private var sidebarNamespace

    var body: some View {
        VStack(alignment: sidebarCollapsed ? .center : .leading, spacing: 0) {
            collapseToggle
            if !sidebarCollapsed {
                branding
            }
            itemList
            Spacer(minLength: 0)
            sidebarBottomButtons
        }
        .padding(.top, 26)
        .padding(.bottom, 16)
        .padding(.horizontal, sidebarCollapsed ? 8 : 12)
        .frame(width: sidebarCollapsed ? 64 : 220)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: sidebarCollapsed)
    }

    private var collapseToggle: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                sidebarCollapsed.toggle()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: sidebarCollapsed ? 44 : 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(0.04))
                )
        }
        .buttonStyle(.plain)
        .help(sidebarCollapsed ? "Expand Sidebar" : "Collapse Sidebar")
        .frame(maxWidth: .infinity, alignment: sidebarCollapsed ? .center : .trailing)
        .padding(.bottom, sidebarCollapsed ? 12 : 8)
    }

    private var branding: some View {
        HStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(0.1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 1)
                        )
                }

            VStack(alignment: .leading, spacing: 2) {
                Text("Settings")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("LLMServerPlus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 16)
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: sidebarCollapsed ? .center : .leading, spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    SidebarItemView(
                        tab: tab,
                        isSelected: selectedTab == tab,
                        isCollapsed: sidebarCollapsed,
                        namespace: sidebarNamespace
                    ) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            selectedTab = tab
                        }
                        if tab == .insights {
                            Task { await viewModel.fetchLog() }
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var sidebarBottomButtons: some View {
        VStack(spacing: 2) {
            SidebarActionButton(icon: "info.circle", label: "About", isCollapsed: sidebarCollapsed) {
                viewModel.showingAbout = true
            }
            SidebarActionButton(
                icon: "rectangle.portrait.and.arrow.right",
                label: "Quit Menubar",
                isCollapsed: sidebarCollapsed
            ) {
                onSelectAlert(.quitMenuBar)
            }
            SidebarActionButton(icon: "power", label: "Quit All", isCollapsed: sidebarCollapsed) {
                onSelectAlert(.quitAll)
            }
        }
        .padding(.top, 8)
    }
}
