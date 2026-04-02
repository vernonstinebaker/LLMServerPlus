import SwiftUI

struct KeyValueRow: View {
    @Binding var key: String
    @Binding var value: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    var separator: String = "="
    var valueIsSecure: Bool = false
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $key, prompt: Text(keyPlaceholder).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background { InputSurface(cornerRadius: 10) }
                .autocorrectionDisabled()

            Text(separator)
                .foregroundStyle(.secondary)
                .font(.system(size: 13, weight: .medium))

            Group {
                if valueIsSecure {
                    SecureField("", text: $value, prompt: Text(valuePlaceholder).foregroundStyle(.tertiary))
                } else {
                    TextField("", text: $value, prompt: Text(valuePlaceholder).foregroundStyle(.tertiary))
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background { InputSurface(cornerRadius: 10) }
            .autocorrectionDisabled()

            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
    }
}
