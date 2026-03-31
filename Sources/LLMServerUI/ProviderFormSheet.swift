import LLMServerModels
import SwiftUI

private struct EnvEntry: Identifiable {
    var id = UUID()
    var key: String
    var value: String
}

public struct ProviderFormSheet: View {
    let editing: RemoteProviderConfig?
    let onSave: (String, String, String, [String: String], Bool) async throws -> Void

    @State private var name: String
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var envEntries: [EnvEntry]
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    public init(
        editing: RemoteProviderConfig?,
        onSave: @escaping (String, String, String, [String: String], Bool) async throws -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        _name = State(initialValue: editing?.name ?? "")
        _baseURL = State(initialValue: editing?.baseURL ?? "")
        _apiKey = State(initialValue: editing?.apiKey ?? "")
        let existingEntries = (editing?.env ?? [:]).sorted { $0.key < $1.key }.map {
            EnvEntry(key: $0.key, value: $0.value)
        }
        _envEntries = State(initialValue: existingEntries)
        _enabled = State(initialValue: editing?.enabled ?? true)
    }

    private var isValid: Bool {
        !name.isEmpty && !baseURL.isEmpty && (!apiKey.isEmpty || envEntries.contains { !$0.key.isEmpty })
    }

    private var envDict: [String: String] {
        Dictionary(uniqueKeysWithValues: envEntries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Provider") {
                    LabeledContent("Name") {
                        TextField("provider-name", text: $name)
                            .autocorrectionDisabled()
                    }
                    LabeledContent("Base URL") {
                        TextField("https://openrouter.ai/api/v1", text: $baseURL)
                            .autocorrectionDisabled()
                    }
                    Toggle("Enabled", isOn: $enabled)
                }

                Section {
                    LabeledContent("API Key") {
                        SecureField("sk-...", text: $apiKey)
                    }
                    ForEach($envEntries) { $entry in
                        LabeledContent {
                            HStack(spacing: 6) {
                                TextField("VARIABLE_NAME", text: $entry.key)
                                    .autocorrectionDisabled()
                                    .frame(maxWidth: .infinity)
                                Text("=")
                                    .foregroundStyle(.secondary)
                                SecureField("value or empty to read from env", text: $entry.value)
                                    .autocorrectionDisabled()
                                    .frame(maxWidth: .infinity)
                                Button {
                                    envEntries.removeAll { $0.id == entry.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        } label: {
                            EmptyView()
                        }
                    }
                    Button {
                        envEntries.append(EnvEntry(key: "", value: ""))
                    } label: {
                        Label("Add Env Variable", systemImage: "plus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                } header: {
                    Text("Authentication")
                } footer: {
                    Text("Provide an inline API Key, or add env variable entries (leave value empty to read from system environment). At least one is required.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let error = saveError {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(editing != nil ? "Edit Provider" : "Add Provider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing != nil ? "Save" : "Add") {
                        Task {
                            isSaving = true
                            saveError = nil
                            do {
                                try await onSave(name, baseURL, apiKey, envDict, enabled)
                                dismiss()
                            } catch {
                                saveError = error.localizedDescription
                            }
                            isSaving = false
                        }
                    }
                    .disabled(!isValid || isSaving)
                }
            }
        }
        .frame(width: 480)
    }
}
