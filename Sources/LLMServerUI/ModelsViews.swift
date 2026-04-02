import SwiftUI
import LLMServerModels

struct ProviderGroupSection: View {
    let provider: String
    let models: [LocalModelInfo]
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeInOut(duration: 0.18), value: isExpanded)
                        .frame(width: 20, alignment: .center)
                    Text(provider)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(models.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
                .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            Divider()
                .opacity(0.4)
                .padding(.leading, 30)

            if isExpanded {
                ForEach(models) { model in
                    ModelRow(model: model, displayName: model.shortName)
                        .padding(.leading, 22)
                }
            }
        }
    }
}

struct ModelRow: View {
    let model: LocalModelInfo
    var displayName: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "cube")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, alignment: .center)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName ?? model.name)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                    if !model.path.isEmpty {
                        Text(model.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                if !model.formattedSize.isEmpty {
                    Text(model.formattedSize)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 9)
            Divider()
                .opacity(0.4)
                .padding(.leading, 30)
        }
    }
}
