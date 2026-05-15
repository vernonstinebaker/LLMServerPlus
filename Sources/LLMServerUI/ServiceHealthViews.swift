import SwiftUI

struct ServiceDot: View {
    let state: ServiceIndicatorState

    private var color: Color {
        switch state {
        case .healthy: .green
        case .degraded: .yellow
        case .unhealthy: .red
        case .unknown: .orange
        case .unavailable: .secondary
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .shadow(
                color: state == .healthy ? .green.opacity(0.5) : state == .degraded ? .yellow.opacity(0.5) : .clear,
                radius: 3
            )
    }
}

struct ServiceHealthPill: View {
    let label: String
    let state: ServiceIndicatorState

    private var color: Color {
        switch state {
        case .healthy: .green
        case .degraded: .yellow
        case .unhealthy: .red
        case .unknown: .orange
        case .unavailable: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            ServiceDot(state: state)
            Text(label)
                .font(.system(size: 11, weight: .medium))
            Text(state.label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            Capsule()
                .fill(color.opacity(0.08))
                .overlay(Capsule().stroke(color.opacity(0.18), lineWidth: 1))
        }
    }
}

struct ProviderCard: View {
    let title: String
    let detail: String
    let badge: String
    var icon: String = "cloud.fill"
    var healthState: ServiceIndicatorState?
    var isEnabled: Bool = true
    var onEdit: (() -> Void)?
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "line.horizontal.3")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(width: 20, alignment: .center)
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, alignment: .center)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        TagBadge(text: badge)
                        if !isEnabled {
                            TagBadge(text: "disabled")
                        }
                        if let state = healthState {
                            ServiceDot(state: state)
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                if let onEdit {
                    Button {
                        onEdit()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Edit")
                }
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
            .padding(.vertical, 9)
            Divider()
                .opacity(0.4)
                .padding(.leading, 50)
        }
        .opacity(isEnabled ? 1.0 : 0.65)
    }
}
