import LLMServerModels
import SwiftUI

struct ProviderFormSheet: View {
    let editing: RemoteProviderConfig?
    let onSave: (String, String, String, String, Bool) async throws -> Void

    @State private var name: String
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var apiKeyEnvVar: String
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    init(
        editing: RemoteProviderConfig?,
        onSave: @escaping (String, String, String, String, Bool) async throws -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        _name = State(initialValue: editing?.name ?? "")
        _baseURL = State(initialValue: editing?.baseURL ?? "")
        _apiKey = State(initialValue: editing?.apiKey ?? "")
        _apiKeyEnvVar = State(initialValue: editing?.apiKeyEnvironmentVariable ?? "")
        _enabled = State(initialValue: editing?.enabled ?? true)
    }

    private var isValid: Bool {
        !name.isEmpty && !baseURL.isEmpty && (!apiKey.isEmpty || !apiKeyEnvVar.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Provider") {
                    LabeledContent("Name") {
                        TextField("openrouter", text: $name)
                            .disabled(editing != nil)
                            .foregroundStyle(editing != nil ? .secondary : .primary)
                    }
                    LabeledContent("Base URL") {
                        TextField("https://openrouter.ai/api/v1", text: $baseURL)
                    }
                    Toggle("Enabled", isOn: $enabled)
                }

                Section {
                    LabeledContent("API Key") {
                        SecureField("sk-...", text: $apiKey)
                    }
                    LabeledContent("Env Variable") {
                        TextField("OPENROUTER_API_KEY", text: $apiKeyEnvVar)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Authentication")
                } footer: {
                    Text("Provide an inline API key or the name of an environment variable. At least one is required.")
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
                                try await onSave(name, baseURL, apiKey, apiKeyEnvVar, enabled)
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
        .frame(width: 440)
    }
}
