import LLMServerModels
import SwiftUI

extension InsightsSettingsTabView {
    private struct SortHeaderLayout {
        let column: InsightsSortColumn
        let width: CGFloat?
        let alignment: Alignment
        var leadingPad: CGFloat = 0
        var trailingPad: CGFloat = 0
    }

    func statsGrid(stats: InsightsStats) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            InsightStatCard(
                label: "Requests",
                value: "\(stats.totalRequests)",
                secondary: "\(stats.successCount) successful"
            )
            InsightStatCard(
                label: "Tokens Generated",
                value: InsightsStats.formatTokenCount(stats.totalCompletionTokens),
                secondary: "\(InsightsStats.formatTokenCount(stats.totalPromptTokens)) prompt"
            )
            InsightStatCard(
                label: "Avg Speed",
                value: stats.avgTokensPerSecond.map { String(format: "%.1f tok/s", $0) } ?? "—",
                secondary: stats.speedSampleCount == 0 ? "no data" : "\(stats.speedSampleCount) samples"
            )
            InsightStatCard(
                label: "Top Model",
                value: stats.topModel?.components(separatedBy: "/").last ?? "—",
                secondary: stats.topModel != nil ? "\(stats.topModelCount) requests" : "no data"
            )
            InsightStatCard(
                label: "Success Rate",
                value: stats.successRate.map { String(format: "%.1f%%", $0) } ?? "—",
                secondary: stats.totalRequests > 0 ? "\(stats.totalRequests - stats.successCount) errors" : "no data"
            )
            InsightStatCard(
                label: "Tracking Since",
                value: stats.trackingSince.map { Self.insightsDateFormatter.string(from: $0) } ?? "—",
                secondary: stats.trackingSince == nil ? "no data" : "\(stats.totalRequests) total"
            )
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    var tableHeader: some View {
        HStack(spacing: 0) {
            sortHeaderButton("Date", layout: .init(column: .date, width: 130, alignment: .leading, leadingPad: 16))
            sortHeaderButton("Model", layout: .init(column: .model, width: nil, alignment: .leading))
            sortHeaderButton("Prompt", layout: .init(column: .prompt, width: 72, alignment: .trailing))
            sortHeaderButton("Completion", layout: .init(column: .completion, width: 84, alignment: .trailing))
            sortHeaderButton("Speed", layout: .init(column: .speed, width: 80, alignment: .trailing))
            sortHeaderButton(
                "Status",
                layout: .init(column: .status, width: 72, alignment: .trailing, trailingPad: 16)
            )
        }
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    var bottomBar: some View {
        HStack {
            let count = filteredSortedInferenceEntries.count
            let total = inferenceEntries.count
            let suffix = total == 1 ? "" : "s"
            if !summarySearchText.isEmpty, count != total {
                Text("\(count) of \(total) inference record\(suffix)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(total) inference record\(suffix)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private func sortHeaderButton(_ title: String, layout: SortHeaderLayout) -> some View {
        Button {
            if sortColumn == layout.column {
                sortAscending.toggle()
            } else {
                sortColumn = layout.column
                sortAscending = layout.column == .date ? false : true
            }
        } label: {
            HStack(spacing: 2) {
                if layout.alignment == .trailing {
                    Spacer(minLength: 0)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(
                    systemName: sortColumn == layout.column && sortAscending ? "chevron.up" : "chevron.down"
                )
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
                .opacity(sortColumn == layout.column ? 1 : 0)
                if layout.alignment == .leading {
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, layout.leadingPad)
            .padding(.trailing, layout.trailingPad)
            .frame(width: layout.width, alignment: layout.alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static let insightsDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()
}
