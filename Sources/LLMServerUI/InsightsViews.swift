import LLMServerModels
import SwiftUI

struct InsightStatCard: View {
    let label: String
    let value: String
    let secondary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(secondary)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background { InputSurface(cornerRadius: 12) }
    }
}

struct InsightsTableRow: View {
    let entry: RequestLogEntry

    private var statusColor: Color {
        switch entry.statusCode {
        case 200 ..< 300: .green
        case 400 ..< 500: .orange
        case 500...: .red
        default: .secondary
        }
    }

    private static let rowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm:ss"
        return f
    }()

    var body: some View {
        HStack(spacing: 0) {
            Text(Self.rowDateFormatter.string(from: entry.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
                .padding(.leading, 16)

            Text(entry.model?.components(separatedBy: "/").last ?? "—")
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(entry.promptTokens.map { "\($0)" } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)

            Text(entry.completionTokens.map { "\($0)" } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .trailing)

            Text(entry.tokensPerSecond.map { String(format: "%.1f", $0) } ?? "—")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)

            Text(String(entry.statusCode))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(statusColor)
                .frame(width: 60, alignment: .trailing)
                .padding(.trailing, 16)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

struct LogEntryRow: View {
    let entry: RequestLogEntry

    private var statusColor: Color {
        switch entry.statusCode {
        case 200 ..< 300: .green
        case 400 ..< 500: .orange
        case 500...: .red
        default: .secondary
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(String(entry.statusCode))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusColor)
                    .frame(width: 36, alignment: .trailing)

                Text(entry.method)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)

                Text(entry.path)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Text(String(format: "%.0f ms", entry.durationMs))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(Self.timeFormatter.string(from: entry.timestamp))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .frame(width: 60, alignment: .trailing)
            }
            if let toolCalls = entry.toolCalls, !toolCalls.isEmpty {
                HStack(spacing: 4) {
                    Spacer().frame(width: 80)
                    ForEach(toolCalls, id: \.self) { tool in
                        Text(tool)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Spacer()
                }
            }
        }
        .padding(.vertical, 5)
    }
}
