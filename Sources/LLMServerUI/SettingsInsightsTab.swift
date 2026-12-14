import LLMServerModels
import SwiftUI

enum InsightsSubTab: String, CaseIterable {
    case summary = "Summary"
    case logs = "Logs"
}

struct InsightsSettingsTabView: View {
    @ObservedObject var viewModel: MenuBarViewModel
    @State var subTab: InsightsSubTab = .summary
    @State var summarySearchText = ""
    @State var logsSearchText = ""
    @State var sortColumn: InsightsSortColumn = .date
    @State var sortAscending = false

    var inferenceEntries: [RequestLogEntry] {
        viewModel.inferenceLog
    }

    var filteredSortedInferenceEntries: [RequestLogEntry] {
        let searched: [RequestLogEntry] = if summarySearchText.isEmpty {
            inferenceEntries
        } else {
            inferenceEntries.filter { entry in
                entry.model?.localizedCaseInsensitiveContains(summarySearchText) ?? false
            }
        }
        return InsightsStats.sort(searched, by: sortColumn, ascending: sortAscending)
    }

    var filteredLogEntries: [RequestLogEntry] {
        guard !logsSearchText.isEmpty else { return viewModel.requestLog }
        return viewModel.requestLog.filter { entry in
            entry.method.localizedCaseInsensitiveContains(logsSearchText) ||
                entry.path.localizedCaseInsensitiveContains(logsSearchText) ||
                String(entry.statusCode).contains(logsSearchText) ||
                (entry.model?.localizedCaseInsensitiveContains(logsSearchText) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            subTabPicker
            Divider()
            switch subTab {
            case .summary: summaryContent
            case .logs: logsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var subTabPicker: some View {
        ZStack {
            HStack {
                Spacer()
                Picker("", selection: $subTab) {
                    ForEach(InsightsSubTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Spacer()
            }
            HStack {
                Spacer()
                SearchField(
                    placeholder: "Search...",
                    text: subTab == .summary ? $summarySearchText : $logsSearchText
                )
                .frame(width: 180)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var summaryContent: some View {
        let stats = InsightsStats(entries: filteredSortedInferenceEntries)
        return List {
            statsGrid(stats: stats)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            tableHeader
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.primary.opacity(0.03))

            Divider().opacity(0.5)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if filteredSortedInferenceEntries.isEmpty {
                insightsEmptyState(
                    icon: "chart.xyaxis.line",
                    title: inferenceEntries.isEmpty ? "No inference requests yet" : "No results",
                    subtitle: inferenceEntries.isEmpty
                        ? "Make a /v1/chat/completions or /v1/messages request to see data here."
                        : "Try a different search term."
                )
            } else {
                ForEach(filteredSortedInferenceEntries) { entry in
                    InsightsTableRow(entry: entry)
                        .listRowSeparator(.visible)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await viewModel.fetchLog() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                bottomBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var logsContent: some View {
        List {
            if filteredLogEntries.isEmpty {
                insightsEmptyState(
                    icon: logsSearchText.isEmpty ? "list.bullet.clock" : "magnifyingglass",
                    title: logsSearchText.isEmpty ? "No requests logged" : "No results",
                    subtitle: logsSearchText.isEmpty
                        ? "All server requests appear here after they are handled."
                        : "Try a different search term."
                )
            } else {
                ForEach(filteredLogEntries) { entry in
                    LogEntryRow(entry: entry)
                        .listRowSeparator(.visible)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await viewModel.fetchLog() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { Task { await viewModel.fetchLog() } }
    }

    private func insightsEmptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}
