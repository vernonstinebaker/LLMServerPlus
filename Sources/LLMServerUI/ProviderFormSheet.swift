import LLMServerModels
import SwiftUI

public struct ProviderFormSheet: View {
    let editing: RemoteProviderConfig?
    let onSave: (String, String, String, [String: String], [String: String], Bool) async throws -> Void

    @State private var name: String
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var envEntries: [EnvEntry]
    @State private var headerEntries: [EnvEntry]
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss)
    private var dismiss

    public init(
        editing: RemoteProviderConfig?,
        onSave: @escaping (String, String, String, [String: String], [String: String], Bool) async throws -> Void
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
        let existingHeaders = (editing?.headers ?? [:]).sorted { $0.key < $1.key }.map {
            EnvEntry(key: $0.key, value: $0.value)
        }
        _headerEntries = State(initialValue: existingHeaders)
        _enabled = State(initialValue: editing?.enabled ?? true)
    }

    private var isValid: Bool {
        !name.isEmpty && !baseURL.isEmpty && (!apiKey.isEmpty || envEntries.contains { !$0.key.isEmpty })
    }

    private var envDict: [String: String] {
        Dictionary(uniqueKeysWithValues: envEntries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    private var headerDict: [String: String] {
        Dictionary(uniqueKeysWithValues: headerEntries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingsSubsection(label: "Provider") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Name") {
                                StyledSettingsTextField(text: $name, placeholder: "provider-name")
                            }
                            SettingsField(label: "Base URL") {
                                StyledSettingsTextField(text: $baseURL, placeholder: "https://openrouter.ai/api/v1")
                            }
                            HStack {
                                Text("Enabled")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Toggle("", isOn: $enabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Authentication") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "API Key") {
                                StyledSecureSettingsTextField(text: $apiKey, placeholder: "sk-...")
                            }

                            ForEach($envEntries) { $entry in
                                KeyValueRow(
                                    key: $entry.key,
                                    value: $entry.value,
                                    keyPlaceholder: "VARIABLE_NAME",
                                    valuePlaceholder: "value or empty to read from env",
                                    valueIsSecure: true,
                                    onRemove: { envEntries.removeAll { $0.id == entry.id } }
                                )
                            }

                            Button {
                                envEntries.append(EnvEntry(key: "", value: ""))
                            } label: {
                                Label("Add Env Variable", systemImage: "plus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)

                            Text(
                                "Provide an inline API Key, or add env variable entries (leave value empty to read from system environment). At least one is required."
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "HTTP Headers") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach($headerEntries) { $entry in
                                KeyValueRow(
                                    key: $entry.key,
                                    value: $entry.value,
                                    keyPlaceholder: "header-name",
                                    valuePlaceholder: "value",
                                    onRemove: { headerEntries.removeAll { $0.id == entry.id } }
                                )
                            }

                            Button {
                                headerEntries.append(EnvEntry(key: "", value: ""))
                            } label: {
                                Label("Add Header", systemImage: "plus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)

                            Text(
                                "Extra headers sent on every request to this provider. Removing a row deletes that header; leave a stored value empty to keep it."
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }

                    if let error = saveError {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                }
                .padding(24)
            }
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
                                try await onSave(name, baseURL, apiKey, envDict, headerDict, enabled)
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
